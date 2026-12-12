#!/usr/bin/env python3
"""Differential harness for Slang automatic differentiation: values, calls and data.

  gen    DIR --seed S --count N [--order2]   write N programs
  run    DIR [--jobs 3] [--runners LIST]      run the runners, store DIR/results.json
  report DIR [--json OUT]                     compare every runner with the oracle, with the
                                              adjoint identity and with the other runners
  shrink DIR PROG RUNNER                      greedily shrink one disagreeing program

Programs are generated in the language of the Lean model `formal/Slang/Diff/Core.lean`
(floats with small integer values, `+ - *`, unary minus, `detach`, `no_diff` parameters and
struct fields, `no_diff` calls of non-differentiable helpers, calls of differentiable helpers with
`in` / `out` / `inout` parameters, float2/float3 with swizzles, float[N] with constant and
run-time indices, structs, `if` and `?:` on non-differentiable conditions, locals assigned more
than once), printed as Slang and flattened to scalar slots for the oracle `diff-oracle`
(formal/DiffOracle.lean).

For each program the driver prints, in this order:
  primal      every output scalar (return value, out / inout parameters)
  fwd i       for every differentiable input scalar i (unit `.d` on i, zero elsewhere): on the
              first one every output's primal `.p`, then for each the `.d` of every
              differentiable output scalar
  bwd o       for every differentiable output scalar o (unit derivative on o): the `.d`
              written for every differentiable input scalar; on the first one also the `.p` of
              every differentiable in / inout pair after the call (must be unchanged). The `.d`
              of `in` pairs is set to 100+i before the call (07-autodiff.md:947: ignored).

With --order2 the programs are straight-line polynomials over scalar `float` parameters with a
`float` result, and the driver prints the Hessian through `fwd_diff(fwd_diff(f))` and
`bwd_diff(fwd_diff(f))`; the expected values come from exact polynomial interpolation of the
oracle's primal values (independent of the AD rules).

Files per program: NAME.json (the program and the expected values), NAME.sx (oracle input),
NAME.main.slang (slangi), NAME.exe.slang, NAME.comp.slang (inputs from a buffer),
NAME.compc.slang (literal inputs).
"""
import argparse, concurrent.futures as cf, glob, json, os, random, re, shutil, struct, subprocess, sys, time
from fractions import Fraction

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.join(REPO, 'build', 'Debug', 'bin')
LIB = os.path.join(REPO, 'build', 'Debug', 'lib')
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'diff-oracle')
TESTDIR = os.path.join(REPO, 'tests', 'lean-verify-diff')
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'diff')
MTLRUN = os.path.join(SCRATCH, 'bin', 'mtlrun')
ST_TARGETS = ('cpu', 'llvm', 'vk')
TIMEOUT_COMPILE = 60
TIMEOUT_ST = 120

# ============================================================== types

STRUCTS = {
    'S1': [('a', 'f', False), ('b', 'f', True), ('c', ('v', 2), False)],
    'S2': [('p', ('v', 3), False), ('q', 'f', False)],
}
COMP = 'xyz'


def leaves(t):
    """[(suffix, nodiff)] of the scalar leaves of type t."""
    if t == 'f':
        return [('', False)]
    if t == 'i':
        return [('', True)]
    if t[0] == 'v':
        return [('.' + COMP[i], False) for i in range(t[1])]
    if t[0] == 'a':
        return [('[%d]' % i, False) for i in range(t[1])]
    if t[0] == 's':
        out = []
        for fname, ft, nd in STRUCTS[t[1]]:
            for suf, nd2 in leaves(ft):
                out.append(('.' + fname + suf, nd or nd2))
        return out
    raise ValueError(t)


def nleaves(t):
    return len(leaves(t))


def tname(t):
    if t == 'f':
        return 'float'
    if t == 'i':
        return 'int'
    if t[0] == 'v':
        return 'float%d' % t[1]
    if t[0] == 's':
        return t[1]
    raise ValueError(t)


def decl(t, name):
    if t != 'f' and t != 'i' and t[0] == 'a':
        return 'float %s[%d]' % (name, t[1])
    return '%s %s' % (tname(t), name)


def sub(t, sel):
    """Type and leaf offset of a selector path inside t."""
    off = 0
    for s in sel:
        if t[0] == 'v':
            i = COMP.index(s)
            t, off = 'f', off + i
        elif t[0] == 'a':
            t, off = 'f', off + s
        elif t[0] == 's':
            for fname, ft, nd in STRUCTS[t[1]]:
                if fname == s:
                    t = ft
                    break
                off += nleaves(ft)
        else:
            raise ValueError((t, sel))
    return t, off


def sel_str(sel):
    out = ''
    for s in sel:
        out += '[%d]' % s if isinstance(s, int) else '.' + s
    return out


def flit(v):
    return '%d.0' % v if v >= 0 else '(-%d.0)' % (-v)


# ============================================================== program representation
#
# Function: dict(name, params=[(name, type, dir, nodiff)], ret=type|None, diff=bool, body=[stmt])
# Places: (var, sel) with sel a tuple of field names, component letters, constant indices.
# Scalar expressions:
#   ('lit', n) ('rd', place) ('ix', arr, idxvar) ('+', a, b) ('-', a, b) ('*', a, b) ('neg', a)
#   ('detach', a) ('cond', c, a, b) with c = ('ivar', name) or a scalar expression,
#   ('fcall', fname, [args]) ('ndcall', gname, [args]) ('dot', placeA, placeB)
# Statements:
#   ('decl', name, type, init) init: list of scalar expressions (one per leaf) or None
#   ('set', place, e)  ('vset', var, comps, [e...])  ('aset', arr, idxvar, e)
#   ('if', c, [stmts], [stmts])  ('call', retplace|None, fname, [args])  ('ret', [e...])
# Arguments: ('e', expr) for scalar in parameters, ('p', place) otherwise.


class Prog:
    def __init__(self, name):
        self.name = name
        self.funcs = []      # helpers then the main function `f`
        self.ndfuncs = []    # non-differentiable helpers
        self.inputs = {}     # param name -> list of leaf values (in / inout)
        self.order2 = False

    def func(self, name):
        for f in self.funcs + self.ndfuncs:
            if f['name'] == name:
                return f
        raise KeyError(name)

    def to_json(self):
        return {'name': self.name, 'funcs': self.funcs, 'ndfuncs': self.ndfuncs,
                'inputs': self.inputs, 'order2': self.order2}

    @staticmethod
    def from_json(j):
        def fix(x):
            if isinstance(x, list):
                return tuple(fix(y) for y in x)
            return x
        p = Prog(j['name'])
        p.order2 = j.get('order2', False)

        def ffix(f):
            f = dict(f)
            f['params'] = [tuple(fix(x) for x in pr) for pr in f['params']]
            f['ret'] = fix(f['ret'])
            f['body'] = [fix(s) for s in f['body']]
            return f
        p.funcs = [ffix(f) for f in j['funcs']]
        p.ndfuncs = [ffix(f) for f in j['ndfuncs']]
        p.inputs = j['inputs']
        return p


def ptype(fn, var, locs):
    for n, t, d, nd in fn['params']:
        if n == var:
            return t
    return locs[var]


# ============================================================== Slang printing

def sl_place(p):
    return p[0] + sel_str(p[1])


def sl_expr(e):
    k = e[0]
    if k == 'lit':
        return flit(e[1])
    if k == 'rd':
        return sl_place(e[1])
    if k == 'ix':
        return '%s[%s]' % (e[1], e[2])
    if k in '+-*':
        return '(%s %s %s)' % (sl_expr(e[1]), k, sl_expr(e[2]))
    if k == 'neg':
        return '(-%s)' % sl_expr(e[1])
    if k == 'detach':
        return 'detach(%s)' % sl_expr(e[1])
    if k == 'cond':
        c = e[1]
        cs = '%s > 0' % c[1] if c[0] == 'ivar' else '%s > 0.0' % sl_expr(c)
        return '((%s) ? %s : %s)' % (cs, sl_expr(e[2]), sl_expr(e[3]))
    if k == 'fcall':
        return '%s(%s)' % (e[1], ', '.join(sl_arg(a) for a in e[2]))
    if k == 'ndcall':
        return '(no_diff %s(%s))' % (e[1], ', '.join(sl_arg(a) for a in e[2]))
    if k == 'dot':
        return 'dot(%s, %s)' % (sl_place(e[1]), sl_place(e[2]))
    raise ValueError(e)


def sl_arg(a):
    return sl_expr(a[1]) if a[0] == 'e' else sl_place(a[1])


def sl_stmts(body, ind):
    out = []
    for s in body:
        k = s[0]
        if k == 'decl':
            name, t, init = s[1], s[2], s[3]
            if init is None:
                out.append(ind + decl(t, name) + ';')
            elif t == 'f':
                out.append(ind + 'float %s = %s;' % (name, sl_expr(init[0])))
            elif t[0] == 'v':
                out.append(ind + '%s %s = %s(%s);' % (tname(t), name, tname(t), ', '.join(sl_expr(x) for x in init)))
            elif t[0] == 'a':
                out.append(ind + 'float %s[%d] = { %s };' % (name, t[1], ', '.join(sl_expr(x) for x in init)))
            else:
                out.append(ind + '%s %s;' % (tname(t), name))
                for (suf, nd), x in zip(leaves(t), init):
                    out.append(ind + '%s%s = %s;' % (name, suf, sl_expr(x)))
        elif k == 'set':
            out.append(ind + '%s = %s;' % (sl_place(s[1]), sl_expr(s[2])))
        elif k == 'vset':
            n = len(s[3])
            out.append(ind + '%s.%s = float%d(%s);' % (s[1], s[2], n, ', '.join(sl_expr(x) for x in s[3])))
        elif k == 'aset':
            out.append(ind + '%s[%s] = %s;' % (s[1], s[2], sl_expr(s[3])))
        elif k == 'if':
            c = s[1]
            cs = '%s > 0' % c[1] if c[0] == 'ivar' else '%s > 0.0' % sl_expr(c)
            out.append(ind + 'if (%s)' % cs)
            out.append(ind + '{')
            out.extend(sl_stmts(s[2], ind + '    '))
            out.append(ind + '}')
            out.append(ind + 'else')
            out.append(ind + '{')
            out.extend(sl_stmts(s[3], ind + '    '))
            out.append(ind + '}')
        elif k == 'call':
            c = '%s(%s)' % (s[2], ', '.join(sl_arg(a) for a in s[3]))
            out.append(ind + ('%s = %s;' % (sl_place(s[1]), c) if s[1] else c + ';'))
        elif k == 'ret':
            t = s[2]
            if t == 'f':
                out.append(ind + 'return %s;' % sl_expr(s[1][0]))
            elif t[0] == 'v':
                out.append(ind + 'return %s(%s);' % (tname(t), ', '.join(sl_expr(x) for x in s[1])))
            else:
                out.append(ind + '%s r_;' % tname(t))
                for (suf, nd), x in zip(leaves(t), s[1]):
                    out.append(ind + 'r_%s = %s;' % (suf, sl_expr(x)))
                out.append(ind + 'return r_;')
        else:
            raise ValueError(s)
    return out


def sl_func(f, attrs=()):
    ps = []
    for n, t, d, nd in f['params']:
        dd = {'in': '', 'out': 'out ', 'inout': 'inout '}[d]
        ps.append('%s%s%s' % (dd, 'no_diff ' if nd else '', decl(t, n)))
    out = list(attrs)
    if f.get('diff', True):
        out.append('[Differentiable]')
    rt = 'void' if f['ret'] is None else tname(f['ret'])
    out.append('%s %s(%s)' % (rt, f['name'], ', '.join(ps)))
    out.append('{')
    out.extend(sl_stmts(f['body'], '    '))
    out.append('}')
    return out


# ============================================================== flattening to the model

class Frame:
    def __init__(self, prog, fn):
        self.prog, self.fn = prog, fn
        self.vars = {}   # name -> (type, base slot, leaf nodiff list)
        self.next = 0
        for n, t, d, nd in fn['params']:
            self.add(n, t, nd)
        self.k = self.next
        self.ret = []
        if fn['ret'] is not None:
            self.ret = list(range(self.next, self.next + nleaves(fn['ret'])))
            self.next += nleaves(fn['ret'])

    def add(self, name, t, nd=False):
        lv = leaves(t)
        self.vars[name] = (t, self.next, [nd or x[1] for x in lv])
        self.next += len(lv)

    def temp(self):
        self.next += 1
        return self.next - 1

    def place(self, p):
        """(type, [slots], [nodiff])"""
        t0, base, nds = self.vars[p[0]]
        t, off = sub(t0, p[1])
        n = nleaves(t)
        return t, list(range(base + off, base + off + n)), nds[off:off + n]


def sx_e(e, fr, pre):
    """Lower a scalar expression; calls are hoisted into `pre`."""
    k = e[0]
    if k == 'lit':
        return '(c %d)' % e[1]
    if k == 'rd':
        t, sl, nds = fr.place(e[1])
        return '(detach (v %d))' % sl[0] if nds[0] else '(v %d)' % sl[0]
    if k == 'ix':
        t, base, nds = fr.vars[e[1]]
        _, kb, _ = fr.vars[e[2]]
        return '(sel %d %d (v %d))' % (base, t[1], kb)
    if k in '+-*':
        return '(%s %s %s)' % (k, sx_e(e[1], fr, pre), sx_e(e[2], fr, pre))
    if k == 'neg':
        return '(neg %s)' % sx_e(e[1], fr, pre)
    if k == 'detach':
        return '(detach %s)' % sx_e(e[1], fr, pre)
    if k == 'cond':
        c = e[1]
        cs = '(v %d)' % fr.vars[c[1]][1] if c[0] == 'ivar' else sx_e(c, fr, pre)
        return '(cond %s %s %s)' % (cs, sx_e(e[2], fr, pre), sx_e(e[3], fr, pre))
    if k in ('fcall', 'ndcall'):
        tmp = fr.temp()
        pre.append(sx_call(fr, [tmp], e[1], e[2], pre))
        return '(detach (v %d))' % tmp if k == 'ndcall' else '(v %d)' % tmp
    if k == 'dot':
        _, a, na = fr.place(e[1])
        _, b, nb = fr.place(e[2])
        terms = ['(* (v %d) (v %d))' % (x, y) for x, y in zip(a, b)]
        acc = terms[0]
        for t in terms[1:]:
            acc = '(+ %s %s)' % (acc, t)
        return acc
    raise ValueError(e)


def sx_call(fr, retslots, fname, args, pre):
    callee = fr.prog.func(fname)
    cfr, cbody = sx_func_body(fr.prog, callee)
    cin, cout = [], []
    cslot = 0
    for (pn, pt, pd, pnd), a in zip(callee['params'], args):
        n = nleaves(pt)
        if a[0] == 'e':
            argsl = [sx_e(a[1], fr, pre)]
        else:
            t, sl, nds = fr.place(a[1])
            argsl = ['(v %d)' % s for s in sl]
        if pd in ('in', 'inout'):
            for j in range(n):
                cin.append('(%d %s)' % (cslot + j, argsl[j]))
        if pd in ('out', 'inout'):
            _, sl, _ = fr.place(a[1])
            for j in range(n):
                cout.append('(%d %d)' % (sl[j], cslot + j))
        cslot += n
    for j, r in enumerate(retslots):
        cout.append('(%d %d)' % (r, cfr.ret[j]))
    return '(call %d %s (%s) (%s))' % (cfr.next, cbody, ' '.join(cin), ' '.join(cout))


def sx_stmts(body, fr):
    out = []
    for s in body:
        k = s[0]
        if k == 'decl':
            fr.add(s[1], s[2])
            if s[3] is not None:
                t, base, nds = fr.vars[s[1]]
                for j, x in enumerate(s[3]):
                    pre = []
                    ex = sx_e(x, fr, pre)
                    out.extend(pre)
                    out.append('(set %d %s)' % (base + j, ex))
        elif k == 'set':
            pre = []
            ex = sx_e(s[2], fr, pre)
            out.extend(pre)
            _, sl, _ = fr.place(s[1])
            out.append('(set %d %s)' % (sl[0], ex))
        elif k == 'vset':
            # Simultaneous: evaluate every component into a temporary first.
            tmps = []
            for x in s[3]:
                pre = []
                ex = sx_e(x, fr, pre)
                out.extend(pre)
                tmp = fr.temp()
                out.append('(set %d %s)' % (tmp, ex))
                tmps.append(tmp)
            for c, tmp in zip(s[2], tmps):
                _, sl, _ = fr.place((s[1], (c,)))
                out.append('(set %d (v %d))' % (sl[0], tmp))
        elif k == 'aset':
            pre = []
            ex = sx_e(s[3], fr, pre)
            out.extend(pre)
            t, base, _ = fr.vars[s[1]]
            _, kb, _ = fr.vars[s[2]]
            out.append('(setsel %d %d (v %d) %s)' % (base, t[1], kb, ex))
        elif k == 'if':
            c = s[1]
            pre = []
            cs = '(v %d)' % fr.vars[c[1]][1] if c[0] == 'ivar' else sx_e(c, fr, pre)
            out.extend(pre)
            a = sx_stmts(s[2], fr)
            b = sx_stmts(s[3], fr)
            out.append('(if %s (seq %s) (seq %s))' % (cs, ' '.join(a), ' '.join(b)))
        elif k == 'call':
            pre = []
            rs = fr.place(s[1])[1] if s[1] else []
            c = sx_call(fr, rs, s[2], s[3], pre)
            out.extend(pre)
            out.append(c)
        elif k == 'ret':
            for j, x in enumerate(s[1]):
                pre = []
                ex = sx_e(x, fr, pre)
                out.extend(pre)
                tmp = fr.temp()
                out.append('(set %d %s)' % (tmp, ex))
                s_ret = fr.ret[j]
                out.append('(set %d (v %d))' % (s_ret, tmp))
        else:
            raise ValueError(s)
    return out


def sx_func_body(prog, fn):
    fr = Frame(prog, fn)
    st = sx_stmts(fn['body'], fr)
    return fr, '(seq %s)' % ' '.join(st) if st else '(skip)'


def sx_program(prog):
    fn = prog.funcs[-1]
    fr, body = sx_func_body(prog, fn)
    dirs, diffs = [], []
    for n, t, d, nd in fn['params']:
        for suf, lnd in leaves(t):
            dirs.append({'in': 'i', 'out': 'o', 'inout': 'x'}[d])
            diffs.append('0' if (nd or lnd) else '1')
    retd = []
    if fn['ret'] is not None:
        retd = ['0' if lnd else '1' for suf, lnd in leaves(fn['ret'])]
    return fr, '(fn %d %d (%s) (%s) (%s) (%s) %s)' % (fr.k, fr.next, ' '.join(dirs), ' '.join(diffs),
                                                  ' '.join(map(str, fr.ret)), ' '.join(retd), body)


# ============================================================== generator

class Gen:
    def __init__(self, prog, rng, order2=False):
        self.p, self.rng, self.order2 = prog, rng, order2
        self.n = 0

    def fresh(self, base):
        self.n += 1
        return '%s%d' % (base, self.n)

    # ---- scope: list of (name, type, nodiff, writable, initialized)

    def scalar_places(self, sc, write=False, diff_only=False):
        out = []
        for v in sc.values():
            if not v['init'] and not write:
                continue
            if write and not v['w']:
                continue
            if v['t'] == 'i':
                continue
            for suf, lnd in leaves(v['t']):
                nd = v['nd'] or lnd
                if diff_only and nd:
                    continue
                sel = parse_suffix(suf)
                out.append(((v['name'], sel), nd))
        return out

    def vec_places(self, sc, n):
        out = []
        for v in sc.values():
            if not v['init']:
                continue
            t = v['t']
            if t == ('v', n):
                out.append((v['name'], ()))
            if t != 'f' and t != 'i' and t[0] == 's':
                for fname, ft, nd in STRUCTS[t[1]]:
                    if ft == ('v', n) and not nd and not v['nd']:
                        out.append((v['name'], (fname,)))
        return out

    def expr(self, sc, depth, helpers):
        r = self.rng
        sp = self.scalar_places(sc)
        if depth <= 0 or r.random() < 0.25:
            if sp and r.random() < 0.8:
                if r.random() < 0.5:
                    return ('rd', r.choice(sp[-3:])[0])   # prefer recent locals
                return ('rd', r.choice(sp)[0])
            return ('lit', r.choice([-2, -1, 1, 2, 3]))
        c = r.random()
        if self.order2:
            if c < 0.35:
                return ('*', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
            if c < 0.6:
                return ('+', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
            if c < 0.75:
                return ('-', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
            if c < 0.8:
                return ('neg', self.expr(sc, depth - 1, helpers))
            pure = [h for h in helpers if all(d == 'in' and t == 'f' for _, t, d, _ in h['params']) and h['ret'] == 'f']
            if pure:
                h = r.choice(pure)
                return ('fcall', h['name'], [('e', self.expr(sc, depth - 1, helpers)) for _ in h['params']])
            return ('*', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
        if c < 0.3:
            return ('*', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
        if c < 0.5:
            return ('+', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
        if c < 0.6:
            return ('-', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
        if c < 0.64:
            return ('neg', self.expr(sc, depth - 1, helpers))
        if c < 0.69:
            return ('detach', self.expr(sc, depth - 1, helpers))
        if c < 0.76:
            ivars = [v['name'] for v in sc.values() if v['t'] == 'i']
            if ivars and r.random() < 0.5:
                cnd = ('ivar', r.choice(ivars))
            else:
                cnd = self.expr(sc, 1, helpers)
            return ('cond', cnd, self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
        if c < 0.82:
            arrs = [v for v in sc.values() if v['init'] and v['t'] not in ('f', 'i') and v['t'][0] == 'a']
            ivars = [v for v in sc.values() if v['t'] == 'i']
            if arrs and ivars:
                a = r.choice(arrs)
                iv = [v for v in ivars if v['max'] <= a['t'][1]]
                if iv:
                    return ('ix', a['name'], r.choice(iv)['name'])
            return ('*', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
        if c < 0.88:
            pure = [h for h in helpers if all(d == 'in' for _, t, d, _ in h['params']) and h['ret'] == 'f']
            if pure:
                h = r.choice(pure)
                args = self.args_for(sc, h, depth, helpers, pure_only=True)
                if args is not None:
                    return ('fcall', h['name'], args)
            return ('+', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
        if c < 0.93:
            if self.p.ndfuncs:
                g = r.choice(self.p.ndfuncs)
                return ('ndcall', g['name'], [('e', self.expr(sc, depth - 1, helpers)) for _ in g['params']])
            return ('-', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))
        n = r.choice([2, 3])
        vp = self.vec_places(sc, n)
        if vp:
            return ('dot', r.choice(vp), r.choice(vp))
        return ('*', self.expr(sc, depth - 1, helpers), self.expr(sc, depth - 1, helpers))

    def args_for(self, sc, h, depth, helpers, pure_only=False):
        """Arguments for a call of h: scalar in -> expression, aggregate in -> place, out/inout
        -> distinct writable places that do not overlap."""
        r = self.rng
        args, used = [], []
        for pn, pt, pd, pnd in h['params']:
            if pd == 'in' and pt == 'f':
                args.append(('e', self.expr(sc, depth - 1, helpers)))
                continue
            cands = []
            for v in sc.values():
                if pd == 'in' and not v['init']:
                    continue
                if pd == 'inout' and not v['init']:
                    continue
                if pd != 'in' and not v['w']:
                    continue
                for sel in sub_places(v['t'], pt):
                    pl = (v['name'], sel)
                    # A differentiable out/inout parameter needs a differentiable place.
                    if pd != 'in' and not pnd and place_has_nodiff(v, sel):
                        continue
                    cands.append(pl)
            if pd != 'in':
                cands = [c for c in cands if not any(overlap(c, u) for u in used)]
            if not cands:
                return None
            pl = r.choice(cands)
            if pd != 'in':
                used.append(pl)
            args.append(('p', pl))
        # in-arguments that read an out/inout place are fine: copy-in happens before the call.
        return args

    def stmt(self, sc, depth, helpers, fn):
        r = self.rng
        c = r.random()
        if self.order2:
            if c < 0.4:
                name = self.fresh('t')
                e = self.expr(sc, 2, helpers)
                sc[name] = dict(name=name, t='f', nd=False, w=True, init=True)
                return [('decl', name, 'f', [e])]
            wp = [p for p, nd in self.scalar_places(sc, write=True) if not nd]
            if wp:
                return [('set', r.choice(wp), self.expr(sc, 2, helpers))]
            return []
        if c < 0.2:
            name = self.fresh('t')
            e = self.expr(sc, 2, helpers)
            sc[name] = dict(name=name, t='f', nd=False, w=True, init=True)
            return [('decl', name, 'f', [e])]
        if c < 0.3:
            t = r.choice([('v', 2), ('v', 3), ('a', 2), ('a', 3), ('s', 'S1'), ('s', 'S2')])
            name = self.fresh({'v': 'v', 'a': 'a', 's': 's'}[t[0]])
            init = []
            for suf, nd in leaves(t):
                e = self.expr(sc, 1, helpers)
                init.append(('detach', e) if nd and not is_const(e) else e)
            sc[name] = dict(name=name, t=t, nd=False, w=True, init=True)
            return [('decl', name, t, init)]
        if c < 0.55:
            wp = self.scalar_places(sc, write=True)
            if wp:
                p, nd = r.choice(wp)
                e = self.expr(sc, 2, helpers)
                if nd and not is_const(e):
                    e = ('detach', e)
                if r.random() < 0.3 and p[0] in sc and sc[p[0]]['init']:
                    e = (r.choice('+*'), ('rd', p), e)   # compound assignment, printed expanded
                    if nd:
                        e = ('detach', e)
                return [('set', p, e)]
            return []
        if c < 0.62:
            vs = [v for v in sc.values() if v['init'] and v['w'] and v['t'] not in ('f', 'i') and v['t'][0] == 'v' and not v['nd']]
            if vs:
                v = r.choice(vs)
                n = v['t'][1]
                k = r.choice([2, n]) if n > 2 else 2
                comps = ''.join(r.sample(COMP[:n], k))
                return [('vset', v['name'], comps, [self.expr(sc, 1, helpers) for _ in comps])]
            return []
        if c < 0.68:
            arrs = [v for v in sc.values() if v['init'] and v['w'] and v['t'] not in ('f', 'i') and v['t'][0] == 'a' and not v['nd']]
            ivars = [v for v in sc.values() if v['t'] == 'i']
            if arrs and ivars:
                a = r.choice(arrs)
                iv = [v for v in ivars if v['max'] <= a['t'][1]]
                if iv:
                    return [('aset', a['name'], r.choice(iv)['name'], self.expr(sc, 2, helpers))]
            return []
        if c < 0.76 and depth > 0:
            ivars = [v['name'] for v in sc.values() if v['t'] == 'i']
            cnd = ('ivar', r.choice(ivars)) if ivars and r.random() < 0.5 else self.expr(sc, 1, helpers)
            # Branches may only assign existing places (no declarations), so that both paths
            # leave the same variables initialized.
            a = self.branch(sc, helpers, fn)
            b = self.branch(sc, helpers, fn)
            return [('if', cnd, a, b)]
        if helpers:
            h = r.choice(helpers)
            args = self.args_for(sc, h, 2, helpers)
            if args is None:
                return []
            ret = None
            if h['ret'] is not None:
                cands = []
                for v in sc.values():
                    if not v['w']:
                        continue
                    for sel in sub_places(v['t'], h['ret']):
                        if place_has_nodiff(v, sel):
                            continue
                        pl = (v['name'], sel)
                        if not any(a[0] == 'p' and overlap(pl, a[1]) for a, (_, _, d, _) in zip(args, h['params']) if d != 'in'):
                            cands.append(pl)
                if h['ret'] == 'f' and r.random() < 0.5 or not cands:
                    name = self.fresh('t')
                    if h['ret'] == 'f':
                        sc[name] = dict(name=name, t='f', nd=False, w=True, init=True)
                        return [('decl', name, 'f', [('lit', 0)]), ('call', (name, ()), h['name'], args)]
                    sc[name] = dict(name=name, t=h['ret'], nd=False, w=True, init=True)
                    return [('decl', name, h['ret'], None), ('call', (name, ()), h['name'], args)]
                ret = r.choice(cands)
            return [('call', ret, h['name'], args)]
        return []

    def branch(self, sc, helpers, fn):
        out = []
        for _ in range(self.rng.randint(1, 2)):
            wp = self.scalar_places(sc, write=True)
            wp = [(p, nd) for p, nd in wp if sc[p[0]]['init']]
            if wp:
                p, nd = self.rng.choice(wp)
                e = self.expr(sc, 2, helpers)
                if nd and not is_const(e):
                    e = ('detach', e)
                out.append(('set', p, e))
        return out

    def ptype_choice(self, allow_int):
        r = self.rng
        if self.order2:
            return 'f'
        c = r.random()
        if c < 0.55:
            return 'f'
        return r.choice([('v', 2), ('v', 3), ('a', 2), ('a', 3), ('s', 'S1'), ('s', 'S2')])

    def function(self, name, helpers, is_main):
        r = self.rng
        params, sc = [], {}
        np_ = r.randint(1, 3) if not is_main else r.randint(2, 4)
        if self.order2:
            np_ = r.randint(1, 2) if not is_main else r.randint(2, 3)
        for i in range(np_):
            t = self.ptype_choice(True)
            if self.order2:
                d = 'in'
            else:
                d = r.choices(['in', 'out', 'inout'], [6, 2, 2])[0]
            nd = (not self.order2) and t == 'f' and d != 'out' and r.random() < 0.15
            pn = 'p%d' % i
            params.append((pn, t, d, nd))
            sc[pn] = dict(name=pn, t=t, nd=nd, w=(d != 'in'), init=(d != 'out'))
        if not self.order2 and r.random() < 0.6:
            mx = r.choice([2, 3])
            params.append(('k', 'i', 'in', False))
            sc['k'] = dict(name='k', t='i', nd=True, w=False, init=True, max=mx)
        if self.order2:
            ret = 'f'
        else:
            ret = r.choice(['f', 'f', 'f', ('v', 2), ('s', 'S1'), None]) if not is_main else r.choice(['f', 'f', ('v', 2), ('s', 'S1'), ('a', 2)])
            if ret is not None and ret != 'f' and ret[0] == 'a':
                ret = 'f'   # arrays as return values are tested separately (Part C)
        if ret is None and not any(d != 'in' for _, _, d, _ in params):
            ret = 'f'
        body = []
        # Every out parameter is written first, from the in parameters.
        for pn, t, d, nd in params:
            if d == 'out':
                for suf, lnd in leaves(t):
                    e = self.expr(sc, 1, helpers)
                    if (nd or lnd) and not is_const(e):
                        e = ('detach', e)
                    body.append(('set', (pn, parse_suffix(suf)), e))
                sc[pn]['init'] = True
        for _ in range(r.randint(3, 6) if self.order2 else r.randint(2, 6)):
            body.extend(self.stmt(sc, 1, helpers, None))
        if ret is not None:
            vals = []
            for suf, lnd in leaves(ret):
                e = self.expr(sc, 2, helpers)
                vals.append(('detach', e) if lnd and not is_const(e) else e)
            body.append(('ret', vals, ret))
        return dict(name=name, params=params, ret=ret, diff=True, body=body)

    def ndfunction(self, name):
        sc = {'a': dict(name='a', t='f', nd=False, w=False, init=True),
              'b': dict(name='b', t='f', nd=False, w=False, init=True)}
        e = self.expr(sc, 2, [])
        return dict(name=name, params=[('a', 'f', 'in', False), ('b', 'f', 'in', False)], ret='f', diff=False,
                    body=[('ret', [e], 'f')])


def parse_suffix(suf):
    out = []
    for m in re.finditer(r'\.(\w+)|\[(\d+)\]', suf):
        out.append(m.group(1) if m.group(1) else int(m.group(2)))
    return tuple(out)


def sub_places(t, want):
    """Selectors of places of type `want` inside a value of type t."""
    out = []
    if t == want:
        out.append(())
    if t not in ('f', 'i'):
        for suf, nd in leaves(t):
            if want == 'f':
                out.append(parse_suffix(suf))
        if t[0] == 's':
            for fname, ft, nd in STRUCTS[t[1]]:
                if ft == want and ft != 'f':
                    out.append((fname,))
    return list(dict.fromkeys(out))


def place_has_nodiff(v, sel):
    if v['nd']:
        return True
    t, off = sub(v['t'], sel)
    return any(nd for _, nd in leaves(v['t'])[off:off + nleaves(t)])


def overlap(a, b):
    if a[0] != b[0]:
        return False
    n = min(len(a[1]), len(b[1]))
    return a[1][:n] == b[1][:n]


def is_const(e):
    return e[0] == 'lit'


def make_prog(name, seed, order2=False):
    rng = random.Random(seed)
    p = Prog(name)
    p.order2 = order2
    g = Gen(p, rng, order2)
    if not order2 and rng.random() < 0.5:
        p.ndfuncs.append(g.ndfunction('g0'))
    helpers = []
    for i in range(rng.randint(0, 3)):
        h = g.function('h%d' % i, list(helpers), False)
        helpers.append(h)
        p.funcs.append(h)
    p.funcs.append(g.function('f', helpers, True))
    # Inputs: every in / inout scalar.
    for n, t, d, nd in p.funcs[-1]['params']:
        if d == 'out':
            continue
        if t == 'i':
            # k is an index into arrays of length >= its bound
            mx = 2
            for st in walk_stmts(p.funcs[-1]['body']):
                pass
            p.inputs[n] = [rng.randint(0, 1)]
        else:
            p.inputs[n] = [rng.randint(-2, 2) for _ in leaves(t)]
    return p


def walk_stmts(body):
    for s in body:
        yield s
        if s[0] == 'if':
            yield from walk_stmts(s[2])
            yield from walk_stmts(s[3])


# ============================================================== driver

class Out:
    """Collects the driver's output statements and their labels."""

    def __init__(self, form):
        self.form = form
        self.labels = []
        self.lines = []

    def emit(self, expr, label, ind='        '):
        if self.form in ('comp', 'compc'):
            self.lines.append(ind + 'outBuf[%d] = asuint(%s);' % (len(self.labels), expr))
        else:
            self.lines.append(ind + 'emit(%s);' % expr)
        self.labels.append(label)


def input_exprs(prog, form):
    """Slang expression for every input scalar: literal or buffer read."""
    fn = prog.funcs[-1]
    vals, idx = {}, 0
    for n, t, d, nd in fn['params']:
        if d == 'out':
            continue
        xs = prog.inputs[n]
        lst = []
        for v in xs:
            if form == 'comp':
                lst.append('int(inBuf[%d])' % idx if t == 'i' else 'float(int(inBuf[%d]))' % idx)
            else:
                lst.append(str(v) if t == 'i' else flit(v))
            idx += 1
        vals[n] = lst
    return vals


def build_value(t, name, xs, ind):
    """Declare `name` of type t holding the scalar expressions xs."""
    if t in ('f', 'i'):
        return [ind + '%s %s = %s;' % (tname(t), name, xs[0])]
    if t[0] == 'v':
        return [ind + '%s %s = %s(%s);' % (tname(t), name, tname(t), ', '.join(xs))]
    if t[0] == 'a':
        return [ind + 'float %s[%d] = { %s };' % (name, t[1], ', '.join(xs))]
    out = [ind + '%s %s;' % (tname(t), name)]
    for (suf, nd), x in zip(leaves(t), xs):
        out.append(ind + '%s%s = %s;' % (name, suf, x))
    return out


def build_diff(t, name, xs, ind):
    """Declare the differential of type t (no_diff leaves skipped) from xs (one per diff leaf)."""
    if t == 'f':
        return [ind + 'float %s = %s;' % (name, xs[0])]
    if t[0] in 'va':
        return build_value(t, name, xs, ind)
    out = [ind + '%s.Differential %s;' % (tname(t), name)]
    dl = [suf for suf, nd in leaves(t) if not nd]
    for suf, x in zip(dl, xs):
        out.append(ind + '%s%s = %s;' % (name, suf, x))
    return out


def driver(prog, form):
    fn = prog.funcs[-1]
    o = Out(form)
    ins = input_exprs(prog, form)
    I = '        '
    # input leaf ids (diff) and output leaf ids, as (param or '@ret', leaf index)
    din, outs_all, dout = [], [], []
    for n, t, d, nd in fn['params']:
        for j, (suf, lnd) in enumerate(leaves(t)):
            if d != 'out' and not (nd or lnd):
                din.append((n, j))
            if d != 'in':
                outs_all.append((n, j))
                if not (nd or lnd):
                    dout.append((n, j))
    if fn['ret'] is not None:
        for j, (suf, lnd) in enumerate(leaves(fn['ret'])):
            outs_all.append(('@ret', j))
            if not lnd:
                dout.append(('@ret', j))
    ptypes = {n: t for n, t, d, nd in fn['params']}
    pdirs = {n: d for n, t, d, nd in fn['params']}
    pnd = {n: nd for n, t, d, nd in fn['params']}
    body = []

    def suffix(n, j):
        t = fn['ret'] if n == '@ret' else ptypes[n]
        return leaves(t)[j][0]

    def is_diff_param(n):
        return not pnd[n] and ptypes[n] != 'i'

    # ---- primal
    body.append('    {')
    args = []
    for n, t, d, nd in fn['params']:
        if d == 'out':
            body.append(I + decl(t, 'a_' + n) + ';')
        else:
            body.extend(build_value(t, 'a_' + n, ins[n], I))
        args.append('a_' + n)
    call = 'f(%s)' % ', '.join(args)
    if fn['ret'] is not None:
        body.append(I + 'let r = %s;' % call)
    else:
        body.append(I + call + ';')
    o.lines = body
    for n, j in outs_all:
        o.emit(('r' if n == '@ret' else 'a_' + n) + suffix(n, j), 'primal %s%s' % (n, suffix(n, j)))
    body.append('    }')

    # ---- forward mode, one unit tangent per differentiable input scalar
    for ii, (tn, tj) in enumerate(din):
        body.append('    {')
        args = []
        for n, t, d, nd in fn['params']:
            if not is_diff_param(n):
                if d == 'out':
                    body.append(I + decl(t, 'a_' + n) + ';')
                else:
                    body.extend(build_value(t, 'a_' + n, ins[n], I))
                args.append('a_' + n)
                continue
            if d == 'out':
                body.append(I + 'DifferentialPair<%s> a_%s;' % (tname_arr(t), n))
                args.append('a_' + n)
                continue
            body.extend(build_value(t, 'p_' + n, ins[n], I))
            dl = [j for j, (suf, lnd) in enumerate(leaves(t)) if not lnd]
            body.extend(build_diff(t, 'd_' + n, [flit(1 if (n == tn and j == tj) else 0) for j in dl], I))
            body.append(I + 'var a_%s = diffPair(p_%s, d_%s);' % (n, n, n))
            args.append('a_' + n)
        call = 'fwd_diff(f)(%s)' % ', '.join(args)
        if fn['ret'] is not None:
            body.append(I + 'let r = %s;' % call)
        else:
            body.append(I + call + ';')

        def pexpr(n, j):
            if n == '@ret':
                return 'r.p' + suffix(n, j)
            if not is_diff_param(n):
                return 'a_' + n + suffix(n, j)
            return 'a_%s.p%s' % (n, suffix(n, j))
        if ii == 0:
            for n, j in outs_all:
                o.emit(pexpr(n, j), 'fwd.p %s%s' % (n, suffix(n, j)))
        for n, j in dout:
            if n == '@ret':
                e = 'r.d' + suffix(n, j)
            else:
                e = 'a_%s.d%s' % (n, suffix(n, j))
            o.emit(e, 'fwd d%s%s/d%s%s' % (n, suffix(n, j), tn, suffix(tn, tj)))
        body.append('    }')

    # ---- reverse mode, one unit derivative per differentiable output scalar
    for oi, (on, oj) in enumerate(dout):
        body.append('    {')
        args = []
        for n, t, d, nd in fn['params']:
            if not is_diff_param(n):
                if d == 'out':
                    continue      # a non-differentiable out parameter is removed (:953)
                body.extend(build_value(t, 'a_' + n, ins[n], I))
                args.append('a_' + n)
                continue
            dl = [j for j, (suf, lnd) in enumerate(leaves(t)) if not lnd]
            if d == 'out':
                body.extend(build_diff(t, 'a_' + n, [flit(1 if (n == on and j == oj) else 0) for j in dl], I))
                args.append('a_' + n)
                continue
            body.extend(build_value(t, 'p_' + n, ins[n], I))
            if d == 'in':
                seeds = [flit(100 + 10 * len(args) + k) for k in range(len(dl))]
            else:
                seeds = [flit(1 if (n == on and j == oj) else 0) for j in dl]
            body.extend(build_diff(t, 'd_' + n, seeds, I))
            body.append(I + 'var a_%s = diffPair(p_%s, d_%s);' % (n, n, n))
            args.append('a_' + n)
        if fn['ret'] is not None and any(not lnd for _, lnd in leaves(fn['ret'])):
            rt = fn['ret']
            dl = [j for j, (suf, lnd) in enumerate(leaves(rt)) if not lnd]
            body.extend(build_diff(rt, 'dres', [flit(1 if (on == '@ret' and j == oj) else 0) for j in dl], I))
            args.append('dres')
        body.append(I + 'bwd_diff(f)(%s);' % ', '.join(args))
        for n, j in din:
            o.emit('a_%s.d%s' % (n, suffix(n, j)), 'bwd d%s%s/d%s%s' % (on, suffix(on, oj), n, suffix(n, j)))
        if oi == 0:
            for n, j in din:
                o.emit('a_%s.p%s' % (n, suffix(n, j)), 'bwd.p %s%s' % (n, suffix(n, j)))
        body.append('    }')
    return o, din, outs_all, dout


def tname_arr(t):
    if t not in ('f', 'i') and t[0] == 'a':
        return 'float[%d]' % t[1]
    return tname(t)


# ---- second order driver: scalar float parameters, float result

def driver2(prog, form):
    fn = prog.funcs[-1]
    o = Out(form)
    ins = input_exprs(prog, form)
    I = '        '
    names = [n for n, t, d, nd in fn['params']]
    body = []
    k = len(names)
    # fwd_diff(fwd_diff(f)) for each pair i <= j
    for i in range(k):
        for j in range(i, k):
            args = []
            for q, n in enumerate(names):
                args.append('diffPair(diffPair(%s, %s), diffPair(%s, 0.0))' % (ins[n][0], flit(int(q == i)), flit(int(q == j))))
            body.append('    {')
            body.append(I + 'let r = fwd_diff(fwd_diff(f))(%s);' % ', '.join(args))
            o.lines = body
            o.emit('r.p.p', 'ff.pp')
            o.emit('r.p.d', 'ff.pd d/d%s' % names[i])
            o.emit('r.d.p', 'ff.dp d/d%s' % names[j])
            o.emit('r.d.d', 'ff.dd d2/d%sd%s' % (names[i], names[j]))
            body.append('    }')
    # Reverse over forward. The guide (07-autodiff.md:885) allows "a single bwd_diff applied to a
    # function that itself uses fwd_diff"; we use that form through a wrapper fd_i(x) =
    # fwd_diff(f)(x, e_i).d, so bwd_diff(fd_i) gives x_k.d = H[k][i]. The direct form
    # bwd_diff(fwd_diff(f)) crashes the compiler (finding F145); DIFF_DIFF_DIRECT_BF=1 selects it.
    if os.environ.get('DIFF_DIFF_DIRECT_BF') != '1':
        o.globals = []
        for i in range(k):
            ps = ', '.join('float %s' % n for n in names)
            args = ', '.join('diffPair(%s, %s)' % (n, flit(int(q == i))) for q, n in enumerate(names))
            o.globals.append('[Differentiable] float fd_%d(%s) { return fwd_diff(f)(%s).d; }' % (i, ps, args))
        for i in range(k):
            body.append('    {')
            for q, n in enumerate(names):
                body.append(I + 'var a_%s = diffPair(%s, 0.0);' % (n, ins[n][0]))
            body.append(I + 'bwd_diff(fd_%d)(%s, 1.0);' % (i, ', '.join('a_' + n for n in names)))
            o.lines = body
            for n in names:
                o.emit('a_%s.d' % n, 'bf.dp d2/d%sd%s' % (n, names[i]))
            body.append('    }')
        return o
    # bwd_diff(fwd_diff(f)): inner tangent e_i, seed (0, 1): x_k.d.p = H[k][i], x_k.d.d = df/dx_k
    for i in range(k):
        body.append('    {')
        for q, n in enumerate(names):
            body.append(I + 'var a_%s = diffPair(diffPair(%s, %s), diffPair(0.0, 0.0));' % (n, ins[n][0], flit(int(q == i))))
        body.append(I + 'bwd_diff(fwd_diff(f))(%s, diffPair(0.0, 1.0));' % ', '.join('a_' + n for n in names))
        o.lines = body
        for n in names:
            o.emit('a_%s.d.p' % n, 'bf.dp d2/d%sd%s' % (n, names[i]))
            o.emit('a_%s.d.d' % n, 'bf.dd d/d%s' % n)
        body.append('    }')
    return o


def slang_source(prog, form):
    out = []
    o = driver2(prog, form) if prog.order2 else driver(prog, form)[0]
    nout = len(o.labels)
    if form in ('comp', 'compc'):
        for t in ST_TARGETS:
            out.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type' % t)
        data = []
        if form == 'comp':
            for n, t, d, nd in prog.funcs[-1]['params']:
                if d != 'out':
                    data.extend(v % (1 << 32) for v in prog.inputs[n])
        out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=inBuf' % ' '.join(map(str, data or [0])))
        out.append('RWStructuredBuffer<uint> inBuf;')
        out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outBuf' % ' '.join(['0'] * max(nout, 1)))
        out.append('RWStructuredBuffer<uint> outBuf;')
    else:
        out.append('[noinline] void emit(float v) { printf("%f\\n", v); }')
    used = set()
    for f in prog.funcs + prog.ndfuncs:
        ts = [p[1] for p in f['params']] + [f['ret']]
        ts += [s[2] for s in walk_stmts(f['body']) if s[0] == 'decl']
        for t in ts:
            if t not in (None, 'f', 'i') and t[0] == 's':
                used.add(t[1])
    for s in sorted(used):
        out.append('struct %s : IDifferentiable' % s)
        out.append('{')
        for fname, ft, nd in STRUCTS[s]:
            out.append('    %s%s;' % ('no_diff ' if nd else '', decl(ft, fname)))
        out.append('}')
    for f in prog.ndfuncs:
        out.extend(sl_func(f))
    for f in prog.funcs:
        out.extend(sl_func(f))
    out.extend(getattr(o, 'globals', []))
    if form in ('comp', 'compc'):
        out.append('[numthreads(1, 1, 1)]')
        out.append('void computeMain()')
    elif form == 'exe':
        out.append('export __extern_cpp int main()')
    else:
        out.append('void main()')
    out.append('{')
    out.extend(o.lines)
    if form == 'exe':
        out.append('    return 0;')
    out.append('}')
    return '\n'.join(out) + '\n', o.labels


def check_lines(expected_bits):
    out = ['// CHECK: type: uint32_t']
    for v in expected_bits:
        out.append('// CHECK-NEXT: {{^}}%d{{$}}' % v)
    return '\n'.join(out) + '\n'


def fbits(v):
    return struct.unpack('<I', struct.pack('<f', float(v)))[0]


def bits_to_float(u):
    return struct.unpack('<f', struct.pack('<I', u % (1 << 32)))[0]


# ============================================================== oracle

def run_oracle(sx):
    pr = subprocess.run([ORACLE], input=sx.encode(), capture_output=True, timeout=120)
    if pr.returncode != 0:
        raise RuntimeError('oracle: ' + pr.stderr.decode()[:300])
    return pr.stdout.decode()


def expected_values(prog):
    """Expected outputs (exact integers or Fractions) in driver order, from the oracle."""
    fr, sx = sx_program(prog)
    fn = prog.funcs[-1]
    x = []
    for n, t, d, nd in fn['params']:
        x.extend(prog.inputs[n] if d != 'out' else [0] * nleaves(t))
    slot = {}
    base = 0
    for n, t, d, nd in fn['params']:
        for j in range(nleaves(t)):
            slot[(n, j)] = base + j
        base += nleaves(t)
    for j, s in enumerate(fr.ret):
        slot[('@ret', j)] = s
    if prog.order2:
        return expected2(prog, sx, x, fr)
    o, din, outs_all, dout = driver(prog, 'main')
    q = '(prim (%s) (%s))\n' % (' '.join(map(str, x)), ' '.join(str(slot[k]) for k in outs_all))
    q += '(jac (%s) (%s) (%s))\n' % (' '.join(map(str, x)), ' '.join(str(slot[k]) for k in dout),
                                    ' '.join(str(slot[k]) for k in din))
    res = run_oracle(sx + '\n' + q)
    lines = res.strip().split('\n')
    prim = [int(v) for v in lines[0].split()[1:]]
    F, B = {}, {}
    for ln in lines[2:]:
        w = ln.split()
        vals = [int(v) for v in w[2:]]
        if w[0] == 'F':
            F[int(w[1])] = vals
        else:
            B[int(w[1])] = vals
    exp = list(prim)
    for ii, k in enumerate(din):
        if ii == 0:
            exp.extend(prim)
        exp.extend(F[slot[k]])
    for oi, k in enumerate(dout):
        exp.extend(B[slot[k]])
        if oi == 0:
            exp.extend(x[slot[i]] for i in din)
    return exp, sx + '\n' + q


def expected2(prog, sx, x, fr):
    """Second order: exact Hessian and gradient by Lagrange interpolation of the primal along
    lines, from the oracle's primal values (no AD rule involved)."""
    k = len(x)
    out_slot = fr.ret[0]
    D = 14   # degree bound check: fit with D+1 points, verify on 2 more

    def line_poly(v):
        pts = list(range(D + 3))
        q = ''.join('(prim (%s) (%d))\n' % (' '.join(str(x[i] + h * v[i]) for i in range(k)), out_slot) for h in pts)
        res = run_oracle(sx + '\n' + q).strip().split('\n')
        ys = [int(l.split()[1]) for l in res]
        coef = interp(pts[:D + 1], ys[:D + 1])
        for h, y in zip(pts[D + 1:], ys[D + 1:]):
            if sum(c * h ** i for i, c in enumerate(coef)) != y:
                raise RuntimeError('degree bound exceeded')
        return coef
    e = lambda i: [1 if q == i else 0 for q in range(k)]
    f0 = run_oracle(sx + '\n(prim (%s) (%d))\n' % (' '.join(map(str, x)), out_slot)).split()[1]
    f0 = int(f0)
    grad, quad = [], {}
    for i in range(k):
        c = line_poly(e(i))
        grad.append(c[1])
        quad[(i, i)] = 2 * c[2]
    H = [[None] * k for _ in range(k)]
    for i in range(k):
        H[i][i] = quad[(i, i)]
    for i in range(k):
        for j in range(i + 1, k):
            v = [a + b for a, b in zip(e(i), e(j))]
            c = line_poly(v)
            H[i][j] = H[j][i] = (2 * c[2] - quad[(i, i)] - quad[(j, j)]) / 2
    exp = []
    for i in range(k):
        for j in range(i, k):
            exp.extend([f0, grad[i], grad[j], H[i][j]])
    direct = os.environ.get('DIFF_DIFF_DIRECT_BF') == '1'
    for i in range(k):
        for q in range(k):
            exp.extend([H[q][i], grad[q]] if direct else [H[q][i]])
    return exp, sx


def interp(xs, ys):
    """Coefficients (Fractions) of the polynomial through the points."""
    n = len(xs)
    coef = [Fraction(0)] * n
    for i in range(n):
        # basis polynomial
        num = [Fraction(1)]
        den = Fraction(1)
        for j in range(n):
            if j == i:
                continue
            num = [Fraction(0)] + num
            for q in range(len(num) - 1):
                num[q] -= xs[j] * num[q + 1]
            den *= xs[i] - xs[j]
        for q in range(n):
            coef[q] += ys[i] * num[q] / den
    return coef


# ============================================================== magnitude guard

def magnitude_ok(exp):
    return all(abs(Fraction(v)) < (1 << 20) for v in exp)


# ============================================================== gen

def write_prog(p, d):
    try:
        exp, sxq = expected_values(p)
    except Exception as e:
        return 'oracle failure: %s' % e
    if not magnitude_ok(exp):
        return 'too large'
    if any(Fraction(v).denominator != 1 for v in exp):
        return 'non-integer expected value'
    exp = [int(v) for v in exp]
    labels = None
    for form in ('main', 'exe', 'comp', 'compc'):
        src, labels = slang_source(p, form)
        if form in ('comp', 'compc'):
            src += check_lines([fbits(v) for v in exp])
        open(os.path.join(d, '%s.%s.slang' % (p.name, form)), 'w').write(src)
    open(os.path.join(d, p.name + '.sx'), 'w').write(sxq)
    meta = {'prog': p.to_json(), 'expected': exp, 'labels': labels}
    json.dump(meta, open(os.path.join(d, p.name + '.json'), 'w'), indent=1)
    return None


def cmd_gen(a):
    os.makedirs(a.dir, exist_ok=True)
    made, skipped = 0, {}
    i = 0
    while made < a.count and i < a.count * 10:
        name = 'p%d_%03d' % (a.seed, made)
        p = make_prog(name, a.seed * 100003 + i, a.order2)
        i += 1
        why = write_prog(p, a.dir)
        if why:
            skipped[why.split(':')[0]] = skipped.get(why.split(':')[0], 0) + 1
            if a.verbose:
                print(name, why)
            continue
        made += 1
    print('generated %d programs (%d attempts; skipped %s)' % (made, i, skipped))


# ============================================================== runners

def sh(cmd, timeout=TIMEOUT_COMPILE, env=None, cwd=None):
    e = dict(os.environ)
    e['DYLD_LIBRARY_PATH'] = LIB
    if env:
        e.update(env)
    t0 = time.time()
    try:
        pr = subprocess.run(cmd, capture_output=True, timeout=timeout, env=e, cwd=cwd)
        return pr.returncode, pr.stdout.decode('utf-8', 'replace'), pr.stderr.decode('utf-8', 'replace'), time.time() - t0
    except subprocess.TimeoutExpired:
        return 'timeout', '', '', time.time() - t0


def floats(text):
    return [float(x) for x in re.findall(r'^\s*(-?\d+\.\d+|-?nan|-?inf)\s*$', text, re.M)]


def first_error(text):
    for pat in (r'VM [^\n]*', r'Assertion[^\n]*', r'error\[?E?\d*\]?[^\n]*', r'Segmentation[^\n]*',
                r'internal error[^\n]*', r'[^\n]*VUID[^\n]*', r'[^\n]*invalid[^\n]*', r'unimplemented[^\n]*'):
        m = re.search(pat, text, re.I)
        if m:
            return m.group(0)[:220]
    return text.strip()[-220:]


def with_release_asserts(cmd, res, **kw):
    msg = (res.get('msg') or '')
    if 'assert' in msg.lower() or 'E99999' in msg:
        rc, out, err, _ = sh(cmd, env={'SLANG_ASSERT': 'release-assert-only'}, **kw)
        res['release_assert_only'] = {'rc': rc, 'msg': first_error(out + err) if rc != 0 else 'ok'}
    return res


def r_slangi(d, n):
    f = os.path.join(d, n + '.main.slang')
    cmd = [BIN + '/slangi', f]
    rc, out, err, _ = sh(cmd)
    if rc == 'timeout':
        return {'status': 'timeout', 'out': floats(out)}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'partial', 'msg': first_error(out + err), 'out': floats(out)})
    return {'status': 'ok', 'out': floats(out)}


def r_exe(d, n):
    f = os.path.join(d, n + '.exe.slang')
    exe = os.path.join(d, n + '.exe')
    cmd = [BIN + '/slangc', f, '-target', 'exe', '-o', exe, '-Xgenericcpp', '-I' + os.path.join(REPO, 'include')]
    rc, out, err, _ = sh(cmd, timeout=120)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)}, timeout=120)
    rc, out, err, _ = sh([exe])
    if os.path.exists(exe):
        os.remove(exe)
    if rc != 0:
        return {'status': 'error', 'msg': 'exit %s %s' % (rc, err[-200:]), 'out': floats(out)}
    return {'status': 'ok', 'out': floats(out)}


def r_metal(d, n, form='comp'):
    f = os.path.join(d, '%s.%s.slang' % (n, form))
    mf = os.path.join(d, '%s.%s.metal' % (n, form))
    cmd = [BIN + '/slangc', f, '-target', 'metal', '-entry', 'computeMain', '-stage', 'compute', '-o', mf]
    rc, out, err, _ = sh(cmd)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)})
    msl = open(mf).read()
    src = open(f).read()
    bufs = {}
    for m in re.finditer(r'(\w+)\s*\[\[buffer\((\d+)\)\]\]', msl):
        bufs[m.group(1)] = int(m.group(2))
    spec = []
    for m in re.finditer(r'//TEST_INPUT:ubuffer\(data=\[([^\]]*)\][^)]*\):(?:out,)?name=(\w+)', src):
        words = m.group(1).split()
        idx = [v for k, v in bufs.items() if k.startswith(m.group(2))]
        if not idx:
            if m.group(2) == 'inBuf':
                continue
            return {'status': 'error', 'msg': 'buffer %s not found in MSL' % m.group(2)}
        spec.append('buf %d %d %s' % (idx[0], len(words), ' '.join(words)))
    sp = mf + '.spec'
    open(sp, 'w').write('\n'.join(spec) + '\n')
    rc, out, err, _ = sh([MTLRUN, mf, 'computeMain', 'safe', sp])
    os.remove(sp)
    os.remove(mf)
    if rc != 0:
        return {'status': 'error', 'msg': first_error(out + err)}
    obuf = [v for k, v in bufs.items() if k.startswith('outBuf')][0]
    m = re.search(r'^buffer\(%d\):([^\n]*)' % obuf, out, re.M)
    if not m:
        return {'status': 'error', 'msg': 'no output buffer'}
    return {'status': 'ok', 'out': [bits_to_float(int(x)) for x in m.group(1).split()]}


def r_compile(d, n, target):
    f = os.path.join(d, n + '.comp.slang')
    o = os.path.join(d, '%s.%s' % (n, {'hlsl': 'hlsl', 'wgsl': 'wgsl', 'glsl': 'glsl', 'spirv': 'spv', 'metal': 'metal'}[target]))
    cmd = [BIN + '/slangc', f, '-target', target, '-entry', 'computeMain', '-stage', 'compute', '-o', o]
    rc, out, err, _ = sh(cmd, env={'SLANG_RUN_SPIRV_VALIDATION': '1'})
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)})
    res = {'status': 'compiled'}
    if target == 'hlsl':
        rc, out, err, _ = sh(['/usr/local/bin/dxc', '-T', 'cs_6_2', '-E', 'computeMain', '-HV', '2021', o, '-Fo', o + '.dxil'])
        res['dxc'] = 'ok' if rc == 0 else first_error(out + err)
        if os.path.exists(o + '.dxil'):
            os.remove(o + '.dxil')
    if target == 'glsl':
        rc, out, err, _ = sh(['glslangValidator', '-S', 'comp', '--target-env', 'vulkan1.2', o, '-o', o + '.spv'])
        res['glslang'] = 'ok' if rc == 0 else first_error(out + err)
        if os.path.exists(o + '.spv'):
            os.remove(o + '.spv')
    if os.path.exists(o):
        os.remove(o)
    return res


LOCAL = {
    'slangi': r_slangi,
    'exe': r_exe,
    'metal': lambda d, n: r_metal(d, n, 'comp'),
    'metalc': lambda d, n: r_metal(d, n, 'compc'),
    'hlsl': lambda d, n: r_compile(d, n, 'hlsl'),
    'wgsl': lambda d, n: r_compile(d, n, 'wgsl'),
    'glsl': lambda d, n: r_compile(d, n, 'glsl'),
    'spirv': lambda d, n: r_compile(d, n, 'spirv'),
}


def actual_result(path):
    txt = open(path, errors='replace').read()
    if not txt.startswith('type:'):
        return {'status': 'error', 'msg': first_error(txt)}
    return {'status': 'ok', 'out': [bits_to_float(int(x)) for x in re.findall(r'^\s*(\d+)\s*$', txt, re.M)]}


def run_slang_test_prog(d, n):
    """Run the comp and compc files of one program (3 targets each) in one slang-test call."""
    sub_ = os.path.basename(os.path.abspath(d))
    td = os.path.join(TESTDIR, '%s_%s' % (sub_, n))
    if os.path.exists(td):
        shutil.rmtree(td)
    os.makedirs(td)
    for form in ('comp', 'compc'):
        shutil.copy(os.path.join(d, '%s.%s.slang' % (n, form)), os.path.join(td, '%s_%s.slang' % (n, form)))
    rel = os.path.relpath(td, REPO)
    rc, out, err, t = sh([BIN + '/slang-test', '-server-count', '1', rel + '/'], timeout=TIMEOUT_ST * 3, cwd=REPO)
    log = out + err
    meta = json.load(open(os.path.join(d, n + '.json')))
    exp = [float(v) for v in meta['expected']]
    results = {}
    for form, pre in (('comp', 'st'), ('compc', 'stc')):
        for i, tg in enumerate(ST_TARGETS):
            key = '%s-%s' % (pre, tg)
            if rc == 'timeout':
                results[key] = {'status': 'timeout'}
                continue
            base = '%s/%s_%s.slang' % (rel, n, form)
            tname_ = base if i == 0 else '%s.%d' % (base, i)
            full = "'%s (%s)'" % (tname_, tg)
            if re.search(r'^passed test: ' + re.escape(full), log, re.M):
                results[key] = {'status': 'ok', 'out': exp}
                continue
            act = os.path.join(REPO, '%s%s.%s.actual.txt' % (base, '' if i == 0 else '.%d' % i, tg))
            if os.path.exists(act):
                results[key] = actual_result(act)
                if results[key]['status'] == 'error':
                    m = re.search(re.escape(full) + r'[^\n]*\n(.*?)(?:^passed|^FAILED|\Z)', log, re.M | re.S)
                    results[key]['msg'] = first_error(log)
                continue
            if re.search(r'ignored test: ' + re.escape(full), log):
                results[key] = {'status': 'skip', 'msg': 'ignored'}
                continue
            results[key] = {'status': 'error', 'msg': first_error(log)}
    with open(os.path.join(d, n + '.slang-test.log'), 'w') as fh:
        fh.write(log)
    shutil.rmtree(td)
    return results


def cmd_run(a):
    d = a.dir
    names = sorted(os.path.basename(p)[:-5] for p in glob.glob(os.path.join(d, 'p*.json')))
    if a.only:
        names = [n for n in names if n in a.only.split(',')]
    rpath = os.path.join(d, 'results.json')
    results = json.load(open(rpath)) if os.path.exists(rpath) else {}
    runners = a.runners.split(',')
    tasks = [(n, r) for n in names for r in runners if r in LOCAL and r not in results.get(n, {})]
    t0 = time.time()
    with cf.ThreadPoolExecutor(a.jobs) as pool:
        futs = {pool.submit(LOCAL[r], d, n): (n, r) for n, r in tasks}
        done = 0
        for fu in cf.as_completed(futs):
            n, r = futs[fu]
            try:
                results.setdefault(n, {})[r] = fu.result()
            except Exception as e:
                results.setdefault(n, {})[r] = {'status': 'harness', 'msg': repr(e)[:200]}
            done += 1
            if done % 25 == 0:
                json.dump(results, open(rpath, 'w'), indent=1)
            if a.budget and time.time() - t0 > a.budget:
                pool.shutdown(wait=True, cancel_futures=True)
                break
    if 'st' in runners:
        todo = [n for n in names if 'st-cpu' not in results.get(n, {})]
        with cf.ThreadPoolExecutor(a.jobs) as pool:
            futs = {pool.submit(run_slang_test_prog, d, n): n for n in todo}
            for fu in cf.as_completed(futs):
                n = futs[fu]
                try:
                    results.setdefault(n, {}).update(fu.result())
                except Exception as e:
                    results.setdefault(n, {})['st-cpu'] = {'status': 'harness', 'msg': repr(e)[:200]}
                json.dump(results, open(rpath, 'w'), indent=1)
                if a.budget and time.time() - t0 > a.budget:
                    pool.shutdown(wait=True, cancel_futures=True)
                    break
    json.dump(results, open(rpath, 'w'), indent=1)
    print('ran %d tasks in %.0fs' % (len(tasks), time.time() - t0))


# ============================================================== report

VALUE_RUNNERS = ('slangi', 'exe', 'st-cpu', 'st-llvm', 'st-vk', 'stc-cpu', 'stc-llvm', 'stc-vk', 'metal', 'metalc')


def adjoint_check(meta, out):
    """Within one runner: fwd tangents vs bwd derivatives (Jacobian both ways), fwd primal vs
    primal, bwd .p vs inputs. Returns a list of mismatching label pairs."""
    labels = meta['labels']
    if len(out) < len(labels):
        return None
    val = dict(zip(labels, out))
    bad = []
    for lab, v in val.items():
        m = re.match(r'fwd d(\S+)/d(\S+)$', lab)
        if m:
            other = 'bwd d%s/d%s' % (m.group(1), m.group(2))
            if other in val and val[other] != v:
                bad.append((lab, v, other, val[other]))
        m = re.match(r'fwd\.p (\S+)$', lab)
        if m and val.get('primal ' + m.group(1)) != v:
            bad.append((lab, v, 'primal ' + m.group(1), val.get('primal ' + m.group(1))))
    return bad


def cmd_report(a):
    d = a.dir
    results = json.load(open(os.path.join(d, 'results.json')))
    per_runner = {}
    findings = []
    for n in sorted(results):
        meta = json.load(open(os.path.join(d, n + '.json')))
        exp = [float(v) for v in meta['expected']]
        labels = meta['labels']
        for r, res in results[n].items():
            pr = per_runner.setdefault(r, {})
            st = res['status']
            if st in ('compiled',):
                extra = [res.get('dxc'), res.get('glslang')]
                bad = [x for x in extra if x not in (None, 'ok')]
                k = 'compiled' if not bad else 'compiled, validator: ' + bad[0][:80]
                pr[k] = pr.get(k, 0) + 1
                if bad:
                    findings.append((n, r, 'validator', bad[0][:160]))
                continue
            out = res.get('out')
            if st in ('error', 'timeout', 'harness', 'skip') or (st == 'partial' and not out):
                k = '%s: %s' % (st, (res.get('msg') or '')[:90])
                pr[k] = pr.get(k, 0) + 1
                findings.append((n, r, st, res.get('msg')))
                continue
            wrong = [(labels[i], exp[i], out[i]) for i in range(min(len(out), len(exp))) if out[i] != exp[i]]
            if st == 'partial' or len(out) != len(exp):
                k = 'partial output (%d of %d) %s' % (len(out), len(exp), (res.get('msg') or '')[:60])
                pr[k] = pr.get(k, 0) + 1
                findings.append((n, r, 'partial', res.get('msg')))
                if wrong:
                    findings.append((n, r, 'wrong', wrong[:6]))
                continue
            if wrong:
                k = 'WRONG'
                pr[k] = pr.get(k, 0) + 1
                adj = adjoint_check(meta, out)
                findings.append((n, r, 'wrong', wrong[:6], 'own adjoint mismatches: %d' % len(adj or [])))
            else:
                pr['agree'] = pr.get('agree', 0) + 1
    print('== per runner')
    for r in sorted(per_runner):
        print('  %s: %s' % (r, json.dumps(per_runner[r], sort_keys=True)))
    print('== disagreements (%d)' % len(findings))
    for f in findings:
        print('  ' + ' | '.join(str(x) for x in f)[:400])
    if a.json:
        json.dump({'per_runner': per_runner, 'findings': findings}, open(a.json, 'w'), indent=1, default=str)


# ============================================================== shrink

def observe(p, d, runner):
    """Run one runner on program p; return ('error', msg) / ('wrong', labels) / ('ok', None)."""
    tmp = os.path.join(d, 'shrink')
    os.makedirs(tmp, exist_ok=True)
    p.name = 'pshrink'
    why = write_prog(p, tmp)
    if why:
        return ('invalid', why)
    meta = json.load(open(os.path.join(tmp, 'pshrink.json')))
    if runner.startswith('st'):
        res = run_slang_test_prog(tmp, 'pshrink').get(runner)
    else:
        res = LOCAL[runner](tmp, 'pshrink')
    exp = [float(v) for v in meta['expected']]
    if res['status'] == 'compiled':
        v = res.get('dxc') or res.get('glslang')
        return ('error', v) if v not in (None, 'ok') else ('ok', None)
    out = res.get('out') or []
    if res['status'] not in ('ok',):
        return ('error', (res.get('msg') or '')[:70])
    bad = tuple(sorted(set(re.sub(r' .*', '', meta['labels'][i]) for i in range(min(len(out), len(exp))) if out[i] != exp[i] and not (out[i] != out[i] and exp[i] != exp[i]))))
    return ('wrong', bad) if bad else ('ok', None)


def disagrees(p, d, runner, want):
    o = observe(p, d, runner)
    if o[0] != want[0]:
        return False
    if o[0] == 'error':
        return re.sub(r'\d+', '', o[1] or '')[:50] == re.sub(r'\d+', '', want[1] or '')[:50]
    return True


def shrink_candidates(p):
    """Smaller programs: drop one statement, replace one expression by a child or a literal."""
    for fi, f in enumerate(p.funcs):
        for si in range(len(f['body'])):
            s = f['body'][si]
            if s[0] in ('decl', 'ret'):
                continue
            q = Prog.from_json(json.loads(json.dumps(p.to_json())))
            del q.funcs[fi]['body'][si]
            yield q
    for fi, f in enumerate(p.funcs):
        for si in range(len(f['body'])):
            for path, e in expr_nodes(f['body'][si]):
                for rep in [('lit', 1)] + [c for c in e[1:] if isinstance(c, tuple) and c and isinstance(c[0], str) and c[0] in EXPR_KINDS]:
                    if rep == e:
                        continue
                    q = Prog.from_json(json.loads(json.dumps(p.to_json())))
                    q.funcs[fi]['body'][si] = replace_at(q.funcs[fi]['body'][si], path, rep)
                    yield q


EXPR_KINDS = {'lit', 'rd', 'ix', '+', '-', '*', 'neg', 'detach', 'cond', 'fcall', 'ndcall', 'dot'}


def expr_nodes(x, path=()):
    if isinstance(x, tuple) and x and isinstance(x[0], str) and x[0] in EXPR_KINDS and x[0] not in ('lit', 'rd'):
        yield path, x
    if isinstance(x, (tuple, list)):
        for i, c in enumerate(x):
            yield from expr_nodes(c, path + (i,))


def replace_at(x, path, rep):
    if not path:
        return rep
    lst = list(x)
    lst[path[0]] = replace_at(lst[path[0]], path[1:], rep)
    return tuple(lst) if isinstance(x, tuple) else lst


def cmd_shrink(a):
    meta = json.load(open(os.path.join(a.dir, a.prog + '.json')))
    p = Prog.from_json(meta['prog'])
    want = observe(p, a.dir, a.runner)
    print('observed:', want)
    if want[0] not in ('error', 'wrong'):
        print('does not disagree')
        return
    changed = True
    while changed:
        changed = False
        for q in shrink_candidates(p):
            try:
                if disagrees(q, a.dir, a.runner, want):
                    p = q
                    changed = True
                    print('shrunk: %d statements' % sum(len(f['body']) for f in p.funcs))
                    break
            except Exception:
                continue
    p.name = a.prog + '_min'
    out = os.path.join(a.dir, 'min')
    os.makedirs(out, exist_ok=True)
    write_prog(p, out)
    print('written', os.path.join(out, p.name + '.main.slang'))


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd')
    g = sp.add_parser('gen')
    g.add_argument('dir')
    g.add_argument('--seed', type=int, default=1)
    g.add_argument('--count', type=int, default=10)
    g.add_argument('--order2', action='store_true')
    g.add_argument('--verbose', action='store_true')
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=3)
    r.add_argument('--runners', default='slangi,exe,metal,metalc,hlsl,glsl,wgsl,spirv,st')
    r.add_argument('--only', default='')
    r.add_argument('--budget', type=int, default=0)
    rp = sp.add_parser('report')
    rp.add_argument('dir')
    rp.add_argument('--json')
    s = sp.add_parser('shrink')
    s.add_argument('dir')
    s.add_argument('prog')
    s.add_argument('runner')
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'report': cmd_report, 'shrink': cmd_shrink}[a.cmd](a)


if __name__ == '__main__':
    main()

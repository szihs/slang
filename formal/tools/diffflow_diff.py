#!/usr/bin/env python3
"""Differential harness for automatic differentiation through control flow.

  gen    DIR --seed S --count N        write N programs
  run    DIR [--jobs 3] [--runners LIST]  run every runner, store DIR/results.json
  report DIR                           compare every runner with the oracle and the adjoint identity
  shrink DIR PROG                      drop statements of one program while a disagreement stays

Each program is one differentiable function `f(float x0, float x1, inout float y, int n0)`
(returning float) plus helpers `g(float a, int m)` and `h(inout float a, float b)`, written in
six variants that must give the same numbers:
  base        [MaxIters] only where the loop count cannot be inferred
  tight       every loop [MaxIters(c)] with c the largest count observed (at least 1)
  loose       non-inferable loops [MaxIters(c+3)]
  unroll      constant-count loops [ForceUnroll]
  recompute   helpers [PreferRecompute]
  checkpoint  helpers [PreferCheckpoint]
For each variant 14 values: f's result and y; for each unit tangent on x0, x1, y the tangents
of (result, y); for each unit adjoint on (result, y) the adjoints of (x0, x1, y).

Files: NAME.sx (the program for diffflow-oracle), NAME.cnt.sx (the same with loop counters),
NAME.main.slang (slangi), NAME.exe.slang, NAME.comp.slang (inputs from a buffer),
NAME.compc.slang (literal inputs), NAME.json.
"""
import argparse, concurrent.futures as cf, glob, json, os, random, re, shutil, struct, subprocess, sys, time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.join(REPO, 'build', 'Debug', 'bin')
LIB = os.path.join(REPO, 'build', 'Debug', 'lib')
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'diffflow-oracle')
TESTDIR = os.path.join(REPO, 'tests', 'lean-verify-diffflow')
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'diffflow')
MTLRUN = os.path.join(SCRATCH, 'mtlrun')   # built from formal/tools/mtlrun.m; needed only for the Metal runner
ST_TARGETS = ('cpu', 'llvm', 'vk')
AVOID = False   # set by --avoid-known: do not generate the shapes of the crashes already found
VARIANTS = ('base', 'tight', 'loose', 'unroll', 'recompute', 'checkpoint')
NV = 14
TIMEOUT_COMPILE = 60
TIMEOUT_ST = 120

# ============================================================== program representation
# Expressions: ('c', v) ('v', var) ('arr', arr, I) ('ofint', I) ('+'|'-'|'*', a, b) ('neg', a)
# Int expressions: ('ilit', c) ('ivar', var) ('i+'|'i-'|'i*', a, b)
# Conditions: ('rlt'|'rle', E, E) ('ilt'|'ile'|'ieq', I, I) ('not', C) ('and'|'or', C, C)
# Statements (lists of them are blocks):
#   ('rset', var, E) ('aset', arr, I, E) ('iset', var, I) ('declint', var, I) ('if', C, A, B)
#   ('for', loop, ivar, lo, hi, body) ('while', loop, C, body) ('dowhile', loop, flag, body, C)
#   ('brk',) ('cont',) ('ret', E) ('switch', kvar, I, [(label, body, hasBreak)], dflt)
#   ('callg', var, E, I) ('callh', var, E)
# Vars: dict(name, slot, kind 'r'|'i'); arrays: dict(name, base, len)


class Loop:
    def __init__(self, lid, static=None, base_max=None):
        self.lid = lid
        self.static = static      # constant trip count when the compiler can infer it
        self.base_max = base_max  # [MaxIters] in the base variant (None: none written)


def fmt_f(v):
    return '%d.0' % v if v >= 0 else '(%d.0)' % v


def sl_I(e):
    k = e[0]
    if k == 'ilit':
        return str(e[1]) if e[1] >= 0 else '(%d)' % e[1]
    if k == 'ivar':
        return e[1]['name']
    op = {'i+': '+', 'i-': '-', 'i*': '*'}[k]
    return '(%s %s %s)' % (sl_I(e[1]), op, sl_I(e[2]))


def sl_E(e):
    k = e[0]
    if k == 'c':
        return fmt_f(e[1])
    if k == 'v':
        return e[1]['name']
    if k == 'arr':
        return '%s[%s]' % (e[1]['name'], sl_I(e[2]))
    if k == 'ofint':
        return 'float(%s)' % sl_I(e[1])
    if k == 'neg':
        return '(-%s)' % sl_E(e[1])
    return '(%s %s %s)' % (sl_E(e[1]), k, sl_E(e[2]))


def sl_C(c):
    k = c[0]
    if k in ('rlt', 'rle'):
        return '(%s %s %s)' % (sl_E(c[1]), '<' if k == 'rlt' else '<=', sl_E(c[2]))
    if k in ('ilt', 'ile', 'ieq'):
        return '(%s %s %s)' % (sl_I(c[1]), {'ilt': '<', 'ile': '<=', 'ieq': '=='}[k], sl_I(c[2]))
    if k == 'not':
        return '(!%s)' % sl_C(c[1])
    return '(%s %s %s)' % (sl_C(c[1]), '&&' if k == 'and' else '||', sl_C(c[2]))


def sx_I(e):
    k = e[0]
    if k == 'ilit':
        return '(ilit %d)' % e[1]
    if k == 'ivar':
        return '(ivar %d)' % e[1]['slot']
    return '(%s %s %s)' % (k, sx_I(e[1]), sx_I(e[2]))


def sx_E(e):
    k = e[0]
    if k == 'c':
        return '(c %d)' % e[1]
    if k == 'v':
        return '(v %d)' % e[1]['slot']
    if k == 'arr':
        return '(arr %d %d %s)' % (e[1]['base'], e[1]['len'], sx_I(e[2]))
    if k == 'ofint':
        return '(ofint %s)' % sx_I(e[1])
    if k == 'neg':
        return '(neg %s)' % sx_E(e[1])
    return '(%s %s %s)' % (k, sx_E(e[1]), sx_E(e[2]))


def sx_C(c):
    k = c[0]
    if k in ('rlt', 'rle'):
        return '(%s %s %s)' % (k, sx_E(c[1]), sx_E(c[2]))
    if k in ('ilt', 'ile', 'ieq'):
        return '(%s %s %s)' % (k, sx_I(c[1]), sx_I(c[2]))
    if k == 'not':
        return '(not %s)' % sx_C(c[1])
    return '(%s %s %s)' % (k, sx_C(c[1]), sx_C(c[2]))


class Prog:
    def __init__(self, name):
        self.name = name
        self.nr = 0
        self.ni = 0
        self.loops = []
        self.f_body = []
        self.g = None   # (params a, m, ret slot, body)
        self.h = None
        self.f_vars = {}
        self.inputs = {}
        self.has_switch = False
        self.fallthrough = False
        self.features = set()

    def rvar(self, name):
        v = {'name': name, 'slot': self.nr, 'kind': 'r'}
        self.nr += 1
        return v

    def ivar(self, name):
        v = {'name': name, 'slot': self.ni, 'kind': 'i'}
        self.ni += 1
        return v

    def arr(self, name, n):
        a = {'name': name, 'base': self.nr, 'len': n}
        self.nr += n
        return a

    def loop(self, static=None, base_max=None):
        l = Loop(len(self.loops), static, base_max)
        self.loops.append(l)
        return l

    # ---------------------------------------------------------- Slang printing
    def loop_attr(self, l, variant, obs):
        if variant == 'tight':
            return '[MaxIters(%d)] ' % (obs.get(l.lid, 0) or l.static or l.base_max or 1)
        if variant == 'loose' and l.static is None:
            return '[MaxIters(%d)] ' % (max(obs.get(l.lid, 0), l.base_max or 0) + 3)
        if variant == 'unroll' and l.static is not None:
            return '[ForceUnroll] '
        if l.base_max is not None:
            return '[MaxIters(%d)] ' % l.base_max
        return ''

    def sl_block(self, body, ind, V, obs, sfx):
        out = []
        for s in body:
            out.extend(self.sl_stmt(s, ind, V, obs, sfx))
        return out

    def sl_stmt(self, s, ind, V, obs, sfx):
        k = s[0]
        p = '    ' * ind
        if k == 'rset':
            return [p + '%s = %s;' % (s[1]['name'], sl_E(s[2]))]
        if k == 'aset':
            return [p + '%s[%s] = %s;' % (s[1]['name'], sl_I(s[2]), sl_E(s[3]))]
        if k == 'iset':
            return [p + '%s = %s;' % (s[1]['name'], sl_I(s[2]))]
        if k == 'declint':
            return [p + 'int %s = %s;' % (s[1]['name'], sl_I(s[2]))]
        if k == 'if':
            out = [p + 'if %s' % sl_C(s[1]), p + '{'] + self.sl_block(s[2], ind + 1, V, obs, sfx) + [p + '}']
            if s[3]:
                out += [p + 'else', p + '{'] + self.sl_block(s[3], ind + 1, V, obs, sfx) + [p + '}']
            return out
        if k == 'for':
            l, iv, lo, hi, body = s[1:]
            return [p + '%sfor (int %s = %s; %s < %s; %s++)' % (self.loop_attr(l, V, obs), iv['name'], sl_I(lo), iv['name'], sl_I(hi), iv['name']),
                    p + '{'] + self.sl_block(body, ind + 1, V, obs, sfx) + [p + '}']
        if k == 'while':
            l, c, body = s[1:]
            return [p + '%swhile %s' % (self.loop_attr(l, V, obs), sl_C(c)), p + '{'] + self.sl_block(body, ind + 1, V, obs, sfx) + [p + '}']
        if k == 'dowhile':
            l, flag, body, c = s[1:]
            return [p + '%sdo' % self.loop_attr(l, V, obs), p + '{'] + self.sl_block(body, ind + 1, V, obs, sfx) + [p + '} while %s;' % sl_C(c)]
        if k == 'brk':
            return [p + 'break;']
        if k == 'cont':
            return [p + 'continue;']
        if k == 'ret':
            return [p + 'return %s;' % sl_E(s[1])]
        if k == 'switch':
            kv, e, cases, dflt = s[1:]
            out = [p + 'switch (%s)' % sl_I(e), p + '{']
            for lab, body, hb in cases:
                out.append(p + 'case %d:' % lab)
                out += self.sl_block(body, ind + 1, V, obs, sfx)
                if hb:
                    out.append(p + '    break;')
            out.append(p + 'default:')
            out += self.sl_block(dflt, ind + 1, V, obs, sfx)
            out.append(p + '    break;')
            out.append(p + '}')
            return out
        if k == 'callg':
            return [p + '%s = g%s(%s, %s);' % (s[1]['name'], sfx, sl_E(s[2]), sl_I(s[3]))]
        if k == 'callh':
            return [p + 'h%s(%s, %s);' % (sfx, s[1]['name'], sl_E(s[2]))]
        raise ValueError(k)

    def slang_funcs(self, V, obs):
        sfx = '_' + V
        hint = {'recompute': '[PreferRecompute]', 'checkpoint': '[PreferCheckpoint]'}.get(V, '')
        out = []
        if self.g:
            a, m, rv, body, locs = self.g
            out.append('[Differentiable]%s' % hint)
            out.append('float g%s(float %s, int %s)' % (sfx, a['name'], m['name']))
            out.append('{')
            for v, init in locs:
                out.append('    float %s = %s;' % (v['name'], sl_E(init)))
            out += self.sl_block(body, 1, V, obs, sfx)
            out.append('}')
        if self.h:
            a, b, body, locs = self.h
            out.append('[Differentiable]%s' % hint)
            out.append('void h%s(inout float %s, float %s)' % (sfx, a['name'], b['name']))
            out.append('{')
            for v, init in locs:
                out.append('    float %s = %s;' % (v['name'], sl_E(init)))
            out += self.sl_block(body, 1, V, obs, sfx)
            out.append('}')
        fv = self.f_vars
        out.append('[Differentiable]')
        out.append('float f%s(float x0, float x1, inout float y, int n0)' % sfx)
        out.append('{')
        for v, init in fv['locals']:
            out.append('    float %s = %s;' % (v['name'], sl_E(init)))
        a = fv['arr']
        out.append('    float %s[%d] = { %s };' % (a['name'], a['len'], ', '.join(sl_E(e) for e in fv['arr_init'])))
        out += self.sl_block(self.f_body, 1, V, obs, sfx)
        out.append('}')
        return out

    def slang(self, form, obs, expected=None, variants=VARIANTS, targets=('cpu', 'llvm')):
        out = []
        x0, x1, y0, n0 = self.inputs['x0'], self.inputs['x1'], self.inputs['y'], self.inputs['n0']
        nout = NV * len(variants)
        if form in ('comp', 'compc'):
            for t in targets:
                out.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type' % t)
            out.append('//TEST_INPUT:ubuffer(data=[%d %d %d %d], stride=4):name=inBuf' % (x0, x1, y0, n0))
            out.append('RWStructuredBuffer<int> inBuf;')
            out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outBuf' % ' '.join(['0'] * nout))
            out.append('RWStructuredBuffer<uint> outBuf;')
            out.append('void put(int k, float v) { outBuf[k] = asuint(v); }')
        else:
            out.append('[noinline] void put(int k, float v) { printf("%f\\n", v); }')
        for V in variants:
            out += self.slang_funcs(V, obs)
        for vi, V in enumerate(variants):
            sfx = '_' + V
            o = vi * NV
            out.append('void run%s(float x0, float x1, float y0, int n0)' % sfx)
            out.append('{')
            out.append('    float yv = y0;')
            out.append('    float r = f%s(x0, x1, yv, n0);' % sfx)
            out.append('    put(%d, r);' % o)
            out.append('    put(%d, yv);' % (o + 1))
            k = o + 2
            for j in range(3):
                t = ['0.0', '0.0', '0.0']
                t[j] = '1.0'
                out.append('    {')
                out.append('        var yp = diffPair(y0, %s);' % t[2])
                out.append('        let d = fwd_diff(f%s)(diffPair(x0, %s), diffPair(x1, %s), yp, n0);' % (sfx, t[0], t[1]))
                out.append('        put(%d, d.d);' % k)
                out.append('        put(%d, yp.d);' % (k + 1))
                out.append('    }')
                k += 2
            for j in range(2):
                w = ['0.0', '0.0']
                w[j] = '1.0'
                out.append('    {')
                out.append('        var p0 = diffPair(x0);')
                out.append('        var p1 = diffPair(x1);')
                out.append('        var py = diffPair(y0, %s);' % w[1])
                out.append('        bwd_diff(f%s)(p0, p1, py, n0, %s);' % (sfx, w[0]))
                out.append('        put(%d, p0.d);' % k)
                out.append('        put(%d, p1.d);' % (k + 1))
                out.append('        put(%d, py.d);' % (k + 2))
                out.append('    }')
                k += 3
            out.append('}')
        if form == 'comp':
            out.append('[numthreads(1,1,1)]')
            out.append('void computeMain()')
            out.append('{')
            args = 'float(inBuf[0]), float(inBuf[1]), float(inBuf[2]), inBuf[3]'
        else:
            if form == 'compc':
                out.append('[numthreads(1,1,1)]')
                out.append('void computeMain()')
            elif form == 'exe':
                out.append('export __extern_cpp int main()')
            else:
                out.append('void main()')
            out.append('{')
            args = '%s, %s, %s, %d' % (fmt_f(x0), fmt_f(x1), fmt_f(y0), n0)
        for V in variants:
            out.append('    run_%s(%s);' % (V, args))
        if form == 'exe':
            out.append('    return 0;')
        out.append('}')
        if expected is not None and form in ('comp', 'compc'):
            out.append('// CHECK: type: uint32_t')
            for v in expected:
                out.append('// CHECK-NEXT: {{^}}%d{{$}}' % f2u(v))
        return '\n'.join(out) + '\n'

    # ---------------------------------------------------------- model
    def sx_block(self, body, ctx):
        parts = [self.sx_stmt(s, ctx) for s in body]
        if not parts:
            return '(skip)'
        return '(seq %s)' % ' '.join(parts)

    def count_wrap(self, l, body_sx, ctx):
        if not ctx.get('count'):
            return body_sx
        c, m = ctx['cnt'][l.lid]
        inc = '(iset %d (i+ (ivar %d) (ilit 1)))' % (c, c)
        upd = '(if (ilt (ivar %d) (ivar %d)) (iset %d (ivar %d)) (skip))' % (m, c, m, c)
        return '(seq %s %s %s)' % (inc, upd, body_sx)

    def count_reset(self, l, ctx):
        if not ctx.get('count'):
            return ''
        return '(iset %d (ilit 0)) ' % ctx['cnt'][l.lid][0]

    def mx(self, l):
        return str(l.base_max) if l.base_max is not None else '-'

    def sx_stmt(self, s, ctx):
        k = s[0]
        if k == 'rset':
            return '(rset %d %s)' % (s[1]['slot'], sx_E(s[2]))
        if k == 'aset':
            return '(aset %d %d %s %s)' % (s[1]['base'], s[1]['len'], sx_I(s[2]), sx_E(s[3]))
        if k in ('iset', 'declint'):
            return '(iset %d %s)' % (s[1]['slot'], sx_I(s[2]))
        if k == 'if':
            return '(if %s %s %s)' % (sx_C(s[1]), self.sx_block(s[2], ctx), self.sx_block(s[3], ctx))
        if k == 'for':
            l, iv, lo, hi, body = s[1:]
            return '(seq %s(for %s %d %s %s %s))' % (self.count_reset(l, ctx), self.mx(l), iv['slot'], sx_I(lo), sx_I(hi),
                                                  self.count_wrap(l, self.sx_block(body, ctx), ctx))
        if k == 'while':
            l, c, body = s[1:]
            return '(seq %s(while %s %s %s))' % (self.count_reset(l, ctx), self.mx(l), sx_C(c), self.count_wrap(l, self.sx_block(body, ctx), ctx))
        if k == 'dowhile':
            l, flag, body, c = s[1:]
            return '(seq %s(dowhile %s %d %s %s))' % (self.count_reset(l, ctx), self.mx(l), flag['slot'],
                                                    self.count_wrap(l, self.sx_block(body, ctx), ctx), sx_C(c))
        if k == 'brk':
            return '(brk)'
        if k == 'cont':
            return '(cont)'
        if k == 'ret':
            return '(seq (rset %d %s) (ret))' % (ctx['rv'], sx_E(s[1]))
        if k == 'switch':
            kv, e, cases, dflt = s[1:]
            cs = ' '.join('(%d %s)' % (lab, self.sx_block(body + ([('brk',)] if hb else []), ctx)) for lab, body, hb in cases)
            return '(switch %d %s (%s) %s)' % (kv['slot'], sx_I(e), cs, self.sx_block(dflt, ctx))
        if k == 'callg':
            a, m, rv, body, locs = self.g
            inner = ['(rset %d %s)' % (a['slot'], sx_E(s[2])), '(iset %d %s)' % (m['slot'], sx_I(s[3]))]
            inner += ['(rset %d %s)' % (v['slot'], sx_E(i)) for v, i in locs]
            c2 = dict(ctx)
            c2['rv'] = rv['slot']
            inner.append(self.sx_block(body, c2))
            return '(seq (call (seq %s)) (rset %d (v %d)))' % (' '.join(inner), s[1]['slot'], rv['slot'])
        if k == 'callh':
            a, b, body, locs = self.h
            inner = ['(rset %d %s)' % (b['slot'], sx_E(s[2]))]
            inner += ['(rset %d %s)' % (v['slot'], sx_E(i)) for v, i in locs]
            inner.append(self.sx_block(body, ctx))
            # copy-in of the inout argument happens before `b` is evaluated (left to right)
            return '(seq (rset %d (v %d)) (call (seq %s)) (rset %d (v %d)))' % (a['slot'], s[1]['slot'], ' '.join(inner), s[1]['slot'], a['slot'])
        raise ValueError(k)

    def sexpr(self, count=False):
        ctx = {'rv': self.f_vars['rv']['slot'], 'count': count}
        ni = self.ni
        if count:
            ctx['cnt'] = {}
            for l in self.loops:
                ctx['cnt'][l.lid] = (ni, ni + 1)
                ni += 2
        fv = self.f_vars
        init = ['(rset %d %s)' % (v['slot'], sx_E(i)) for v, i in fv['locals']]
        a = fv['arr']
        init += ['(rset %d %s)' % (a['base'] + j, sx_E(e)) for j, e in enumerate(fv['arr_init'])]
        body = '(call (seq %s %s))' % (' '.join(init), self.sx_block(self.f_body, ctx))
        ints = ' '.join(str(ctx['cnt'][l.lid][1]) for l in self.loops) if count else ''
        return ('(prog %d (rinit (0 %d) (1 %d) (2 %d)) (iinit (0 %d)) (inputs 0 1 2) (outputs %d 2) (ints %s)\n %s)\n'
                % (self.nr, self.inputs['x0'], self.inputs['x1'], self.inputs['y'], self.inputs['n0'], fv['rv']['slot'], ints, body))


def f2u(v):
    return struct.unpack('<I', struct.pack('<f', float(v)))[0]


def u2f(u):
    return struct.unpack('<f', struct.pack('<I', u & 0xffffffff))[0]


# ============================================================== generator


class Gen:
    def __init__(self, p, rng):
        self.p = p
        self.rng = rng
        self.depth = 0

    def lit(self):
        return ('c', self.rng.choice([-2, -1, 1, 2, 3]))

    def small_E(self, reals, ints, arrs, mul=True):
        """A small expression: a linear combination with at most one product."""
        r = self.rng
        def atom():
            k = r.random()
            if k < 0.6:
                return ('v', r.choice(reals))
            if k < 0.75 and arrs:
                a, idx = r.choice(arrs)
                return ('arr', a, idx)
            if k < 0.85 and ints:
                return ('ofint', ('ivar', r.choice(ints)))
            return self.lit()
        e = atom()
        n = r.randint(0, 2)
        for _ in range(n):
            op = r.choice(['+', '-', '+'])
            e = (op, e, atom())
        if mul and r.random() < 0.5:
            e = ('*', e, ('v', r.choice(reals)) if r.random() < 0.7 else self.lit())
        return e

    def cond(self, reals, ints):
        r = self.rng
        k = r.random()
        if k < 0.45 or not ints:
            return (r.choice(['rlt', 'rle']), ('v', r.choice(reals)), ('c', r.randint(-3, 6)))
        if k < 0.8:
            return (r.choice(['ilt', 'ile', 'ieq']), ('ivar', r.choice(ints)), ('ilit', r.randint(0, 3)))
        return (r.choice(['and', 'or']), self.cond(reals, ints), self.cond(reals, ints))

    def simple(self, reals, ints, arrs, lhs):
        """An assignment to one of `lhs`."""
        v = self.rng.choice(lhs)
        e = self.small_E(reals, ints, arrs)
        if self.rng.random() < 0.6 or (AVOID and v['name'] in ('y', 'ha')):
            # (AVOID: R5, an inout overwritten by a derivative-free value)
            e = ('+', ('v', v), e)
        return ('rset', v, e)

    def guard_exit(self, reals, ints, kind, retE=None):
        c = self.cond(reals, ints)
        if kind == 'ret':
            return ('if', c, [('ret', retE)], [])
        return ('if', c, [(kind,)], [])

    def loop_body(self, reals, ints, arrs, lhs, allow_exit=True, nstmt=None, ret_ok=True, cont_ok=True, brk_ok=True):
        r = self.rng
        body = []
        for _ in range(nstmt or r.randint(1, 3)):
            body.append(self.simple(reals, ints, arrs, lhs))
        if allow_exit and r.random() < 0.5:
            kinds = (['brk'] if brk_ok else []) + (['cont'] if cont_ok else []) + (['ret'] if ret_ok else [])
            if not kinds:
                return body
            kind = r.choice(kinds)
            pos = r.randint(0, len(body))
            body.insert(pos, self.guard_exit(reals, ints, kind, self.small_E(reals, ints, arrs, mul=False)))
            self.p.features.add(kind)
        return body


def make_prog(name, seed, k):
    rng = random.Random('%d/%d' % (seed, k))
    p = Prog(name)
    G = Gen(p, rng)
    x0, x1, y = p.rvar('x0'), p.rvar('x1'), p.rvar('y')
    rv = p.rvar('_ret')
    n0 = p.ivar('n0')
    locs = [p.rvar('r%d' % j) for j in range(3)]
    a = p.arr('a', 4)
    p.f_vars = {'rv': rv, 'locals': [(locs[0], ('v', x0)), (locs[1], ('v', x1)), (locs[2], ('c', 1))],
                'arr': a, 'arr_init': [('v', x0), ('v', x1), ('v', y), ('c', 1)]}
    p.inputs = {'x0': rng.choice([-2, -1, 1, 2, 3]), 'x1': rng.choice([-2, -1, 1, 2]),
                'y': rng.choice([-1, 1, 2]), 'n0': rng.randint(0, 4)}
    reals = [x0, x1, y] + locs
    lhs = locs + [y]
    # helpers
    if rng.random() < 0.6:
        ga, gm, grv = p.rvar('ga'), p.ivar('gm'), p.rvar('_gret')
        gs = p.rvar('gs')
        q = p.ivar('q')
        gl = p.loop(None, 4)
        body = G.loop_body([ga, gs], [q, gm], [], [gs], allow_exit=True, ret_ok=True)
        # make the 'ret' expression use g's own variables
        p.g = (ga, gm, grv, [('for', gl, q, ('ilit', 0), ('ivar', gm), body), ('ret', ('+', ('v', gs), ('v', ga)))],
               [(gs, ('v', ga))])
        p.features.add('call-loop')
    if rng.random() < 0.5:
        ha, hb = p.rvar('ha'), p.rvar('hb')
        q2 = p.ivar('q2')
        K = rng.randint(1, 3)
        hl = p.loop(K, None)
        body = G.loop_body([ha, hb], [q2], [], [ha], allow_exit=True, ret_ok=False)
        p.h = (ha, hb, [('for', hl, q2, ('ilit', 0), ('ilit', K), body)], [])
        p.features.add('inout-call')
    blocks = rng.sample(['const_for', 'input_for', 'while', 'dowhile', 'nested2', 'nested3', 'overwrite',
                         'callg', 'switch', 'callh', 'array', 'early_ret_if'], rng.randint(2, 4))
    allints = [n0]
    for b in blocks:
        if b == 'callg' and not p.g:
            b = 'const_for'
        if b == 'callh' and not p.h:
            b = 'array'
        p.features.add(b)
        if b == 'const_for':
            i = p.ivar('i%d' % p.ni)
            K = rng.randint(1, 4)
            l = p.loop(K, None)
            p.f_body.append(('for', l, i, ('ilit', 0), ('ilit', K), G.loop_body(reals, allints + [i], [(a, ('ivar', i))], lhs)))
        elif b == 'input_for':
            i = p.ivar('i%d' % p.ni)
            l = p.loop(None, 4)
            p.f_body.append(('for', l, i, ('ilit', 0), ('ivar', n0), G.loop_body(reals, allints + [i], [(a, ('ivar', i))], lhs)))
        elif b == 'while':
            kv = p.ivar('k%d' % p.ni)
            K = rng.randint(2, 4)
            l = p.loop(None, K)
            v = rng.choice(locs)
            if AVOID:
                # The bound test at the top of the body enters the body K+1 times.
                l.base_max = K + 1
                # Avoids the known crashes: `&&` in a while condition, `continue` in a while body.
                c = ('rlt', ('v', v), ('c', rng.randint(0, 8)))
                # ... and R4 (a `break` at the end of a while body): the bound test comes first.
                body = [('if', ('ile', ('ilit', K), ('ivar', kv)), [('brk',)], []),
                        ('iset', kv, ('i+', ('ivar', kv), ('ilit', 1)))] + G.loop_body(reals, allints + [kv], [], lhs, cont_ok=False, brk_ok=False)
                body.append(('rset', v, ('+', ('v', v), ('c', rng.choice([1, 2])))))
            else:
                c = ('and', ('rlt', ('v', v), ('c', rng.randint(0, 8))), ('ilt', ('ivar', kv), ('ilit', K)))
                body = [('iset', kv, ('i+', ('ivar', kv), ('ilit', 1)))] + G.loop_body(reals, allints + [kv], [], lhs)
                body.append(('rset', v, ('+', ('v', v), ('c', rng.choice([1, 2])))))
            p.f_body += [('declint', kv, ('ilit', 0)), ('while', l, c, body)]
        elif b == 'dowhile':
            kv = p.ivar('k%d' % p.ni)
            flag = p.ivar('_f%d' % p.ni)
            K = rng.randint(1, 4)
            l = p.loop(None, K)
            v = rng.choice(locs)
            body = [('iset', kv, ('i+', ('ivar', kv), ('ilit', 1)))] + G.loop_body(reals, allints + [kv], [], lhs)
            c = ('and', ('ilt', ('ivar', kv), ('ilit', K)), ('rlt', ('v', v), ('c', rng.randint(0, 8))))
            p.f_body += [('declint', kv, ('ilit', 0)), ('dowhile', l, flag, body, c)]
        elif b == 'nested2':
            i, j = p.ivar('i%d' % p.ni), p.ivar('j%d' % (p.ni + 1))
            K = rng.randint(1, 3)
            lo, li = p.loop(K, None), p.loop(None, K)
            inner = ('for', li, j, ('ilit', 0), ('i+', ('ivar', i), ('ilit', 1)), G.loop_body(reals, allints + [i, j], [(a, ('ivar', j))], lhs))
            outer_body = [inner] if rng.random() < 0.5 else [G.simple(reals, allints + [i], [], lhs), inner]
            if rng.random() < 0.4:
                outer_body.append(G.guard_exit(reals, allints + [i], rng.choice(['brk', 'cont'])))
            p.f_body.append(('for', lo, i, ('ilit', 0), ('ilit', K), outer_body))
        elif b == 'nested3':
            i, j, l3 = p.ivar('i%d' % p.ni), p.ivar('j%d' % (p.ni + 1)), p.ivar('l%d' % (p.ni + 2))
            K = rng.randint(1, 3)
            L1, L2, L3 = p.loop(K, None), p.loop(None, K), p.loop(None, K)
            inner = ('for', L3, l3, ('ilit', 0), ('i+', ('ivar', j), ('ilit', 1)), G.loop_body(reals, allints + [i, j, l3], [(a, ('ivar', l3))], lhs, nstmt=1))
            mid = ('for', L2, j, ('ilit', 0), ('i+', ('ivar', i), ('ilit', 1)), [inner])
            p.f_body.append(('for', L1, i, ('ilit', 0), ('ilit', K), [mid]))
        elif b == 'overwrite':
            o = p.rvar('o%d' % p.nr)
            i = p.ivar('i%d' % p.ni)
            K = rng.randint(1, 4)
            l = p.loop(K, None)
            p.f_vars['locals'].append((o, ('c', 0)))
            body = [('rset', o, ('*', ('v', rng.choice([x0, x1, y])), ('+', ('ofint', ('ivar', i)), ('v', rng.choice(locs)))))]
            p.f_body.append(('for', l, i, ('ilit', 0), ('ilit', K), body))
            p.f_body.append(('rset', rng.choice(locs), ('+', ('v', rng.choice(locs)), ('v', o))))
        elif b == 'callg':
            i = p.ivar('i%d' % p.ni)
            K = rng.randint(1, 3)
            l = p.loop(K, None)
            v = rng.choice(locs)
            t = p.rvar('t%d' % p.nr)
            p.f_vars['locals'].append((t, ('c', 0)))
            body = [('callg', t, G.small_E(reals, [], [], mul=False), ('ivar', i)), ('rset', v, ('+', ('v', v), ('v', t)))]
            p.f_body.append(('for', l, i, ('ilit', 0), ('ilit', K), body))
        elif b == 'callh':
            i = p.ivar('i%d' % p.ni)
            K = rng.randint(1, 3)
            l = p.loop(K, None)
            v = rng.choice(lhs)
            p.f_body.append(('for', l, i, ('ilit', 0), ('ilit', K), [('callh', v, G.small_E(reals, [], [], mul=False))]))
        elif b == 'switch':
            p.has_switch = True
            kv = p.ivar('_sw%d' % p.ni)
            i = p.ivar('i%d' % p.ni)
            K = rng.randint(1, 4)
            l = p.loop(K, None)
            cases = []
            ft = rng.random() < 0.35 and not AVOID
            for lab in range(rng.randint(1, 3)):
                hb = not (ft and lab == 0)
                cases.append((lab, [G.simple(reals, allints + [i], [], lhs)], hb))
            if ft:
                p.fallthrough = True
                p.features.add('fallthrough')
            sw = ('switch', kv, ('i+', ('ivar', n0), ('ivar', i)), cases, [G.simple(reals, allints + [i], [], lhs)])
            p.f_body.append(('for', l, i, ('ilit', 0), ('ilit', K), [sw]))
        elif b == 'array':
            i = p.ivar('i%d' % p.ni)
            K = rng.randint(1, 4)
            l = p.loop(K, None)
            v = rng.choice(locs)
            body = [('aset', a, ('ivar', i), ('+', ('*', ('arr', a, ('ivar', i)), ('v', rng.choice([x0, x1]))), ('v', v))),
                    ('rset', v, ('+', ('v', v), ('arr', a, ('ivar', i))))]
            p.f_body.append(('for', l, i, ('ilit', 0), ('ilit', K), body))
        elif b == 'early_ret_if':
            c1, c2 = G.cond(reals, allints), G.cond(reals, allints)
            p.f_body.append(('if', c1, [('if', c2, [('ret', G.small_E(reals, allints, [], mul=False))], [G.simple(reals, allints, [], lhs)])], []))
    p.f_body.append(('ret', ('+', ('+', ('v', locs[0]), ('v', locs[1])), ('+', ('v', locs[2]), ('arr', a, ('ilit', rng.randint(0, 3)))))))
    p.features.discard('ret')
    if any(s[0] == 'ret' for s in walk(p.f_body)):
        p.features.add('early-return')
    return p


def walk(body):
    for s in body:
        yield s
        k = s[0]
        if k == 'if':
            yield from walk(s[2]); yield from walk(s[3])
        elif k in ('for',):
            yield from walk(s[5])
        elif k == 'while':
            yield from walk(s[3])
        elif k == 'dowhile':
            yield from walk(s[3])
        elif k == 'switch':
            for _, b, _ in s[3]:
                yield from walk(b)
            yield from walk(s[4])


def run_oracle(sx):
    pr = subprocess.run([ORACLE], input=sx.encode(), capture_output=True, timeout=120)
    out = pr.stdout.decode()
    if pr.returncode != 0:
        raise RuntimeError('oracle: ' + out + pr.stderr.decode())
    res = {'fwd': {}, 'bwd': {}}
    for line in out.splitlines():
        ps = line.split()
        if ps[0] == 'primal':
            res['primal'] = [int(x) for x in ps[1:]]
        elif ps[0] == 'fwd':
            res['fwd'][int(ps[1])] = [int(x) for x in ps[2:]]
        elif ps[0] == 'bwd':
            res['bwd'][int(ps[1])] = [int(x) for x in ps[2:]]
        elif ps[0] == 'itersok':
            res['itersok'] = ps[1] == 'true'
        elif ps[0] == 'ints':
            res['ints'] = [int(x) for x in ps[1:]]
        elif ps[0] == 'maxabs':
            res['maxabs'] = int(ps[1])
    return res


def expected14(p, orc):
    rvs = p.f_vars['rv']['slot']
    e = list(orc['primal'])
    for x in (0, 1, 2):
        e += orc['fwd'][x]
    for yy in (rvs, 2):
        e += orc['bwd'][yy]
    return e


LIM = 1 << 20


def write_prog(p, d):
    sx = p.sexpr()
    orc = run_oracle(sx)
    cnt = run_oracle(p.sexpr(count=True))
    obs = {l.lid: v for l, v in zip(p.loops, cnt['ints'])}
    exp = expected14(p, orc)
    if orc['maxabs'] > LIM or any(abs(v) > LIM for v in exp):
        return None
    if not orc['itersok']:
        raise RuntimeError('%s: base MaxIters exceeded in the model' % p.name)
    full = exp * len(VARIANTS)
    files = {'sx': sx, 'cnt.sx': p.sexpr(count=True), 'exe.slang': p.slang('exe', obs),
             'comp.slang': p.slang('comp', obs, full), 'compc.slang': p.slang('compc', obs, full),
             # MoltenVK cannot run the six-variant file (an observation); vk runs the base variant alone
             'compv.slang': p.slang('comp', obs, exp, variants=('base',), targets=('vk',)),
             'compcv.slang': p.slang('compc', obs, exp, variants=('base',), targets=('vk',))}
    if not p.has_switch:
        files['main.slang'] = p.slang('main', obs)
    for k, v in files.items():
        with open(os.path.join(d, '%s.%s' % (p.name, k)), 'w') as f:
            f.write(v)
    meta = {'name': p.name, 'expected': exp, 'obs': obs, 'features': sorted(p.features), 'inputs': p.inputs,
            'switch': p.has_switch, 'fallthrough': p.fallthrough, 'loops': len(p.loops),
            'depth': max_depth(p.f_body), 'avoid': AVOID, 'seedk': list(getattr(p, 'seedk', (0, 0)))}
    with open(os.path.join(d, p.name + '.json'), 'w') as f:
        json.dump(meta, f)
    return meta


def max_depth(body, d=0):
    m = d
    for s in body:
        k = s[0]
        if k == 'for':
            m = max(m, max_depth(s[5], d + 1))
        elif k == 'while':
            m = max(m, max_depth(s[3], d + 1))
        elif k == 'dowhile':
            m = max(m, max_depth(s[3], d + 1))
        elif k == 'if':
            m = max(m, max_depth(s[2], d), max_depth(s[3], d))
        elif k == 'switch':
            for _, b, _ in s[3]:
                m = max(m, max_depth(b, d))
    return m


def cmd_gen(a):
    global AVOID
    AVOID = a.avoid_known
    os.makedirs(a.dir, exist_ok=True)
    k, made, rejected = 0, 0, 0
    while made < a.count:
        name = 'p%d_%03d' % (a.seed, made)
        p = make_prog(name, a.seed, k)
        k += 1
        p.seedk = (a.seed, k - 1)
        if write_prog(p, a.dir) is None:
            rejected += 1
            continue
        made += 1
    print('wrote %d programs to %s (%d rejected for magnitude)' % (made, a.dir, rejected))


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


def fnums(text):
    return [float(x) for x in re.findall(r'^\s*(-?\d+\.\d+)\s*$', text, re.M)]


def first_error(text):
    for pat in (r'VM [^\n]*', r'assert failure[^\n]*', r'Assertion[^\n]*', r'error\[?E?\d*\]?[^\n]*', r'Segmentation[^\n]*',
                r'internal error[^\n]*', r'[^\n]*VUID[^\n]*', r'[^\n]*invalid[^\n]*'):
        m = re.search(pat, text, re.I)
        if m:
            return m.group(0)[:240]
    return text.strip()[-240:]


def with_release_asserts(cmd, res, **kw):
    msg = res.get('msg') or ''
    if 'assert' in msg.lower() or 'E99999' in msg or 'E99997' in msg:
        rc, out, err, _ = sh(cmd, env={'SLANG_ASSERT': 'release-assert-only'}, **kw)
        res['release_assert_only'] = {'rc': rc, 'msg': first_error(out + err) if rc != 0 else 'ok'}
    return res


def r_slangi(d, n):
    f = os.path.join(d, n + '.main.slang')
    if not os.path.exists(f):
        return {'status': 'skip', 'msg': 'switch (slangi has no switch)'}
    cmd = [BIN + '/slangi', f]
    rc, out, err, t = sh(cmd)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err), 'out': fnums(out)})
    return {'status': 'ok', 'out': fnums(out), 'time': t}


def r_exe(d, n):
    f = os.path.join(d, n + '.exe.slang')
    exe = os.path.join(d, n + '.exe')
    cpp = os.path.join(d, n + '.cpp')
    cmd = [BIN + '/slangc', f, '-target', 'exe', '-o', exe, '-Xgenericcpp', '-I' + os.path.join(REPO, 'include')]
    rc, out, err, t = sh(cmd, timeout=120)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)}, timeout=120)
    res = {'compile_time': t}
    rc, out, err, _ = sh([exe], timeout=20)
    os.remove(exe)
    if rc != 0:
        res.update({'status': 'error', 'msg': 'exit %s %s' % (rc, err[-200:]), 'out': fnums(out)})
        return res
    res.update({'status': 'ok', 'out': fnums(out)})
    return res


def r_metal(d, n):
    f = os.path.join(d, n + '.comp.slang')
    mf = os.path.join(d, n + '.metal')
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
    return {'status': 'ok', 'out': [u2f(int(x)) for x in m.group(1).split()]}


def r_compile(d, n, target):
    f = os.path.join(d, n + '.comp.slang')
    o = os.path.join(d, '%s.%s' % (n, {'hlsl': 'hlsl', 'wgsl': 'wgsl', 'glsl': 'glsl', 'spirv': 'spv', 'metal': 'metal'}[target]))
    cmd = [BIN + '/slangc', f, '-target', target, '-entry', 'computeMain', '-stage', 'compute', '-o', o]
    rc, out, err, t = sh(cmd, env={'SLANG_RUN_SPIRV_VALIDATION': '1'})
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)})
    res = {'status': 'compiled', 'bytes': os.path.getsize(o), 'time': t}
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
    os.remove(o)
    return res


LOCAL = {
    'slangi': r_slangi,
    'exe': r_exe,
    'metal': r_metal,
    'hlsl': lambda d, n: r_compile(d, n, 'hlsl'),
    'wgsl': lambda d, n: r_compile(d, n, 'wgsl'),
    'glsl': lambda d, n: r_compile(d, n, 'glsl'),
    'spirv': lambda d, n: r_compile(d, n, 'spirv'),
}


def actual_result(path):
    txt = open(path, errors='replace').read()
    if not txt.startswith('type:'):
        other = path[:-4]
        txt2 = open(other, errors='replace').read() if os.path.exists(other) else ''
        return {'status': 'error', 'msg': first_error(txt + txt2)}
    return {'status': 'ok', 'out': [u2f(int(x)) for x in re.findall(r'^\s*(\d+)\s*$', txt, re.M)]}


def st_keys():
    for form, pre, ts in (('comp', 'st', ('cpu', 'llvm')), ('compc', 'stc', ('cpu', 'llvm')), ('compv', 'st', ('vk',)), ('compcv', 'stc', ('vk',))):
        for i, t in enumerate(ts):
            yield form, t, '%s-%s' % (pre, t), i


def run_slang_test_prog(d, n):
    sub = os.path.basename(os.path.abspath(d))
    td = os.path.join(TESTDIR, '%s_%s' % (sub, n))
    if os.path.exists(td):
        shutil.rmtree(td)
    os.makedirs(td)
    for form in ('comp', 'compc', 'compv', 'compcv'):
        shutil.copy(os.path.join(d, '%s.%s.slang' % (n, form)), os.path.join(td, '%s_%s.slang' % (n, form)))
    rel = os.path.relpath(td, REPO)
    rc, out, err, t = sh([BIN + '/slang-test', '-server-count', '1', rel + '/'], timeout=TIMEOUT_ST * 6, cwd=REPO)
    log = out + err
    with open(os.path.join(d, n + '.slang-test.log'), 'w') as fh:
        fh.write(log)
    meta = json.load(open(os.path.join(d, n + '.json')))
    results = {}
    for form, tg, key, i in st_keys():
        base = '%s/%s_%s.slang' % (rel, n, form)
        tname = base if i == 0 else '%s.%d' % (base, i)
        full = "'%s (%s)'" % (tname, tg)
        if rc == 'timeout':
            results[key] = {'status': 'timeout'}
            continue
        if re.search(r'^passed test: ' + re.escape(full), log, re.M):
            results[key] = {'status': 'ok', 'out': [float(v) for v in meta['expected'] * (1 if tg == 'vk' else len(VARIANTS))]}
            continue
        act = os.path.join(REPO, '%s%s.%s.actual.txt' % (base, '' if i == 0 else '.%d' % i, tg))
        if os.path.exists(act):
            results[key] = actual_result(act)
            continue
        if re.search(r'ignored test: ' + re.escape(full), log):
            results[key] = {'status': 'skip', 'msg': 'ignored'}
            continue
        m = re.search(r'^FAILED test: ' + re.escape(full) + r'[^\n]*\n((?:[^\n]*\n){0,6})', log, re.M)
        results[key] = {'status': 'error', 'msg': first_error(log[log.find(full):][:3000]) if full in log else 'no result'}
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
    done = 0
    with cf.ThreadPoolExecutor(a.jobs) as pool:
        futs = {pool.submit(LOCAL[r], d, n): (n, r) for n, r in tasks}
        for fu in cf.as_completed(futs):
            n, r = futs[fu]
            try:
                results.setdefault(n, {})[r] = fu.result()
            except Exception as e:
                results.setdefault(n, {})[r] = {'status': 'harness', 'msg': repr(e)[:200]}
            done += 1
            if done % 25 == 0:
                json.dump(results, open(rpath, 'w'), indent=1)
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
    json.dump(results, open(rpath, 'w'), indent=1)
    print('results in', rpath)


# ============================================================== report

FIELDS = ['f', 'y'] + ['fwd%s.%s' % (x, o) for x in ('x0', 'x1', 'y') for o in ('f', 'y')] + \
         ['bwd%s.%s' % (o, x) for o in ('f', 'y') for x in ('x0', 'x1', 'y')]


def same(a, b):
    return a == b or (a == 0 and b == 0)


def adjoint_ok(v):
    """Jacobian from fwd (rows: outputs f,y; cols x0,x1,y) against the bwd rows."""
    fwd = {(o, x): v[2 + 2 * xi + oi] for xi, x in enumerate('012') for oi, o in enumerate('fy')}
    bwd = {(o, x): v[8 + 3 * oi + xi] for oi, o in enumerate('fy') for xi, x in enumerate('012')}
    return [k for k in fwd if not same(fwd[k], bwd[k])]


def classify(meta, res):
    exp = meta['expected']
    out = {}
    for r, v in res.items():
        if v.get('status') == 'compiled':
            continue
        if v.get('status') != 'ok' and not v.get('out'):
            out[r] = {'status': v.get('status'), 'msg': v.get('msg', ''), 'rao': v.get('release_assert_only')}
            continue
        o = v.get('out', [])
        per = {}
        for vi, V in enumerate(VARIANTS[:1] if r.endswith('-vk') else VARIANTS):
            seg = o[vi * NV:(vi + 1) * NV]
            if len(seg) < NV:
                per[V] = {'short': len(seg)}
                continue
            bad = [FIELDS[k] for k in range(NV) if not same(seg[k], exp[k])]
            adj = adjoint_ok(seg)
            if bad or adj:
                per[V] = {'wrong': bad, 'adjoint_broken': ['%s/%s' % kk for kk in adj], 'got': seg}
        out[r] = {'status': v.get('status'), 'per': per, 'msg': v.get('msg', '')}
    return out


def cmd_report(a):
    d = a.dir
    results = json.load(open(os.path.join(d, 'results.json')))
    tot = {}
    flagged = []
    for n in sorted(results):
        meta = json.load(open(os.path.join(d, n + '.json')))
        cl = classify(meta, results[n])
        for r, c in cl.items():
            t = tot.setdefault(r, {})
            if 'per' in c:
                if c['per']:
                    key = 'value-mismatch' if c['status'] == 'ok' else 'partial'
                    flagged.append((n, r, c, meta['features']))
                else:
                    key = 'agree'
            else:
                key = c['status']
                if key not in ('skip',):
                    flagged.append((n, r, c, meta['features']))
            t[key] = t.get(key, 0) + 1
        for r, v in results[n].items():
            if v.get('status') == 'compiled':
                t = tot.setdefault(r, {})
                ext = [k for k in ('dxc', 'glslang') if k in v and v[k] != 'ok']
                key = 'compiled' + ('+%s-rejects' % ext[0] if ext else '')
                t[key] = t.get(key, 0) + 1
                if ext:
                    flagged.append((n, r, {'status': key, 'msg': v[ext[0]]}, meta['features']))
    print(json.dumps(tot, indent=1, sort_keys=True))
    if a.verbose:
        for n, r, c, f in flagged:
            print(n, r, json.dumps(c)[:400], f)
    groups = {}
    for n, r, c, f in flagged:
        msg = c.get('msg') or ''
        key = re.sub(r'\d+', '#', msg[:90]) if 'per' not in c else 'values:' + ','.join(sorted(c['per']))
        groups.setdefault((r, key), []).append(n)
    for (r, key), ns in sorted(groups.items()):
        print('%-8s %4d  %s  e.g. %s' % (r, len(ns), key, ' '.join(ns[:4])))


# ============================================================== shrink


def paths(body, pre=()):
    """Every statement position in a block tree, as (path to its list, index)."""
    for i, s in enumerate(body):
        yield pre, i
        k = s[0]
        if k == 'if':
            yield from paths(s[2], pre + ((i, 2),))
            yield from paths(s[3], pre + ((i, 3),))
        elif k == 'for':
            yield from paths(s[5], pre + ((i, 5),))
        elif k in ('while', 'dowhile'):
            yield from paths(s[3], pre + ((i, 3),))


def get_list(body, pre):
    for i, f in pre:
        body = body[i][f]
    return body


def edit(body, pre, i, repl):
    """A copy of `body` where the statement at (pre, i) is replaced by the list `repl`."""
    if not pre:
        return body[:i] + repl + body[i + 1:]
    (j, f), rest = pre[0], pre[1:]
    s = list(body[j])
    s[f] = edit(s[f], rest, i, repl)
    return body[:j] + [tuple(s)] + body[j + 1:]


def check(p, d, how):
    """Run one predicate on the base variant of `p`: returns a signature string."""
    name = p.name
    if how.startswith('compile:'):
        # compile:<target>[:<extra slangc option>...], e.g. compile:cpp:-g
        parts = how.split(':')
        tgt, extra = parts[1], parts[2:]
        f = os.path.join(d, name + '.comp.slang')
        open(f, 'w').write(p.slang('comp', {}, None, variants=('base',)))
        cmd = [BIN + '/slangc', f, '-target', tgt, '-entry', 'computeMain', '-stage', 'compute', '-o', os.path.join(d, name + '.out')] + extra
        rc, out, err, _ = sh(cmd, env={'SLANG_RUN_SPIRV_VALIDATION': '1'})
        return 'rc=%s %s' % (rc, first_error(out + err)[:60] if rc != 0 else '')
    if how in ('exe', 'slangi', 'metal'):
        try:
            orc = run_oracle(p.sexpr())
        except Exception as e:
            return 'oracle-error'
        exp = expected14(p, orc)
        if how == 'exe':
            f = os.path.join(d, name + '.exe.slang')
            open(f, 'w').write(p.slang('exe', {}, None, variants=('base',)))
            r = r_exe(d, name)
        elif how == 'metal':
            f = os.path.join(d, name + '.comp.slang')
            open(f, 'w').write(p.slang('comp', {}, None, variants=('base',)))
            r = r_metal(d, name)
        else:
            f = os.path.join(d, name + '.main.slang')
            open(f, 'w').write(p.slang('main', {}, None, variants=('base',)))
            r = r_slangi(d, name)
        if r['status'] != 'ok':
            return 'status=%s %s' % (r['status'], (r.get('msg') or '')[:60])
        bad = [FIELDS[k] for k in range(NV) if k < len(r['out']) and not same(r['out'][k], exp[k])]
        return 'wrong:' + ','.join(bad) if bad else 'agree'
    raise ValueError(how)


def cmd_shrink(a):
    meta = json.load(open(os.path.join(a.dir, a.prog + '.json')))
    seed, k = meta['seedk']
    global AVOID
    AVOID = meta.get('avoid', False)
    p = make_prog(a.prog, seed, k)
    wd = os.path.join(a.dir, 'shrink_' + a.prog)
    os.makedirs(wd, exist_ok=True)
    sig = check(p, wd, a.how)
    print('signature:', sig)
    if a.match:
        want = lambda s: a.match in s
    elif sig.startswith('wrong:'):
        want = lambda s: s.startswith('wrong:')
    else:
        want = lambda s: s == sig
    if not want(sig):
        print('the base variant does not show the wanted signature; nothing to shrink')
        return
    changed = True
    while changed:
        changed = False
        for pre, i in reversed(list(paths(p.f_body))):
            lst = get_list(p.f_body, pre)
            if i >= len(lst):
                continue
            s = lst[i]
            cands = [[]]
            if s[0] == 'if':
                cands += [list(s[2]), list(s[3])]
            if s[0] == 'for':
                cands.append(list(s[5]))
            if s[0] in ('while', 'dowhile'):
                cands.append(list(s[3]))
            for c in cands:
                if c == [s]:
                    continue
                old = p.f_body
                try:
                    p.f_body = edit(old, pre, i, c)
                    if not any(t[0] == 'ret' for t in p.f_body[-1:]):
                        raise ValueError
                    ok = want(check(p, wd, a.how))
                except Exception:
                    ok = False
                if ok:
                    changed = True
                    break
                p.f_body = old
            if changed:
                break
    print('final signature:', check(p, wd, a.how))
    used_g = any(t[0] == 'callg' for t in walk(p.f_body))
    used_h = any(t[0] == 'callh' for t in walk(p.f_body))
    if not used_g:
        p.g = None
    if not used_h:
        p.h = None
    out = os.path.join(wd, a.prog + '.min.slang')
    form = 'comp' if (a.how.startswith('compile') or a.how == 'metal') else ('exe' if a.how == 'exe' else 'main')
    open(out, 'w').write(p.slang(form, {}, None, variants=('base',)))
    open(os.path.join(wd, a.prog + '.min.sx'), 'w').write(p.sexpr())
    print(open(out).read())


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd')
    g = sp.add_parser('gen'); g.add_argument('dir'); g.add_argument('--seed', type=int, default=1); g.add_argument('--count', type=int, default=10)
    g.add_argument('--avoid-known', action='store_true')
    r = sp.add_parser('run'); r.add_argument('dir'); r.add_argument('--jobs', type=int, default=3)
    r.add_argument('--runners', default='slangi,exe,metal,hlsl,wgsl,glsl,spirv,st'); r.add_argument('--only', default='')
    rp = sp.add_parser('report'); rp.add_argument('dir'); rp.add_argument('-v', '--verbose', action='store_true')
    sh_ = sp.add_parser('shrink'); sh_.add_argument('dir'); sh_.add_argument('prog'); sh_.add_argument('how')
    sh_.add_argument('--match', default='')
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'report': cmd_report, 'shrink': cmd_shrink}[a.cmd](a)


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Differential harness for parameter passing, aliasing and order of evaluation.

  gen    DIR --seed S --count N [--cases K]   write N programs (several cases each)
  run    DIR [--jobs 4] [--runners LIST]       run every runner, store DIR/results.json
  report DIR [--json OUT]                      classify every case on every runner
  shrink DIR PROG CASE RUNNER                  isolate one case and re-run one runner
  reject DIR                                   compile-only checks of what must be rejected

Every program is written as
  NAME.sx                 the flat program read by `param-oracle` (formal/ParamOracle.lean)
  NAME.main.slang         slangi (no globals: slangi cannot emit static globals)
  NAME.exe.slang          slangc -target exe
  NAME.comp[.V].slang     compute shader, inputs read from a buffer   (slang-test cpu/llvm/vk)
  NAME.compc[.V].slang    the same with literal inputs                (slang-test cpu/llvm/vk)
                          V = '' | noinl | finl: helpers marked [noinline] / [ForceInline]
  NAME.json               the cases, their output slots, their documented status and the
                          oracle's answer under every meaning

A case's documented status is one of
  defined   the documents fix the answer (no out/inout argument overlaps another argument or a
            global the callee touches; all meanings in the oracle agree)
  ub        the documents call the program undefined (an out/inout argument overlaps another
            argument, or a global the callee reads or writes)
  silent    the documents say nothing (order of evaluation of arguments/operands)
  index     the argument places do not overlap but one argument changes another's index; the
            documents do not say when the written-back place is evaluated
  undef     an out parameter is read before it is written (its value is not fixed)

Each observed output of a case is classified by the meanings of the oracle that give it:
copy (copy-in/copy-out), reference, borrow (in by reference too), or neither.
"""
import argparse, concurrent.futures as cf, glob, json, os, random, re, shutil, subprocess, sys, time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.join(REPO, 'build', 'Debug', 'bin')
LIB = os.path.join(REPO, 'build', 'Debug', 'lib')
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'param-oracle')
TESTDIR = os.path.join(REPO, 'tests', 'lean-verify-param')
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'param')
MTLRUN = os.path.join(SCRATCH, 'mtlrun')
ST_TARGETS = ('cpu', 'llvm', 'vk')
VARIANTS = ('', 'noinl', 'finl')
REF_MEANING = 'copy/lr/wblr/pre'

# ============================================================== types and layout


class Struct:
    def __init__(self, name, fields):
        self.name, self.fields = name, fields   # fields: [(name, type)]
        self.props = []                          # (name, field, k): get = field + k
        self.sub = None                          # (arrayfield, k): this[i] = arrayfield[i] + k
        self.methods = []


def U():
    return ('u',)


def vec(n):
    return ('vec', n)


def mat(r, c):
    return ('mat', r, c)


def arr(n, t):
    return ('arr', n, t)


def st(s):
    return ('struct', s)


def size(t):
    k = t[0]
    if k == 'u':
        return 1
    if k == 'vec':
        return t[1]
    if k == 'mat':
        return t[1] * t[2]
    if k == 'arr':
        return t[1] * size(t[2])
    return sum(size(ft) for _, ft in t[1].fields)


def elem(t):
    """(element type, stride) of an indexable type."""
    if t[0] == 'vec':
        return U(), 1
    if t[0] == 'mat':
        return vec(t[2]), t[2]
    if t[0] == 'arr':
        return t[2], size(t[2])
    raise ValueError(t)


def field(t, name):
    off = 0
    for fn, ft in t[1].fields:
        if fn == name:
            return ft, off
        off += size(ft)
    raise KeyError(name)


def stype(t):
    k = t[0]
    if k == 'u':
        return 'uint'
    if k == 'vec':
        return 'uint%d' % t[1]
    if k == 'mat':
        return 'uint%dx%d' % (t[1], t[2])
    if k == 'struct':
        return t[1].name
    raise ValueError(t)


def decl(t, name):
    if t[0] == 'arr':
        dims = ''
        while t[0] == 'arr':
            dims += '[%d]' % t[1]
            t = t[2]
        return '%s %s%s' % (stype(t), name, dims)
    return '%s %s' % (stype(t), name)


def leaves(t):
    """Selector lists reaching every scalar of `t`."""
    if t[0] == 'u':
        return [[]]
    if t[0] == 'struct':
        return [[('f', fn)] + l for fn, ft in t[1].fields for l in leaves(ft)]
    n = t[1]
    e, _ = elem(t)
    return [[('c', k)] + l for k in range(n) for l in leaves(e)]


class Var:
    def __init__(self, name, t, glob=False):
        self.name, self.t, self.glob, self.base = name, t, glob, None


def P(v, *sels):
    return ('pl', v, list(sels))


def lit(n):
    return ('lit', n % (1 << 32))


def rd(p):
    return ('rd', p)


def add(a, b):
    return ('add', a, b)


def sub(a, b):
    return ('sub', a, b)


def mul(a, b):
    return ('mul', a, b)


def mod(a, n):
    return ('mod', a, n)


def call(fn, *args):
    return ('call', fn, list(args))


class Fn:
    def __init__(self, name, params, body, ret=True, locals_=(), method_of=None, defaults=None,
                 mutating=False):
        self.name, self.params, self.body, self.ret = name, params, body, ret
        self.locals = list(locals_)
        self.method_of, self.defaults, self.mutating = method_of, defaults or {}, mutating
        self.index = None


class Case:
    def __init__(self, shape, status, locals_, body, note=''):
        self.shape, self.status, self.locals, self.body, self.note = shape, status, locals_, body, note
        self.uses_global = False


# ============================================================== printing: s-expression


def place_type(p):
    """Type of a place (for swizzles: a vector)."""
    _, v, sels = p
    t = v.t
    for s in sels:
        if s[0] == 'f':
            t, _ = field(t, s[1])
        elif s[0] in ('c', 'i'):
            t, _ = elem(t)
        elif s[0] == 'swz':
            t = vec(len(s[1])) if len(s[1]) > 1 else U()
        elif s[0] in ('prop', 'sub'):
            t = U()
    return t


def sx_place(p, frame):
    _, v, sels = p
    t, off, dyn = v.t, v.base, []
    i = 0
    while i < len(sels):
        s = sels[i]
        if s[0] == 'f':
            t, o = field(t, s[1])
            off += o
        elif s[0] == 'c':
            t, stride = elem(t)
            off += s[1] * stride
        elif s[0] == 'i':
            t, stride = elem(t)
            dyn.append((stride, s[1]))
        elif s[0] == 'swz':
            comps = ['xyzw'.index(ch) for ch in s[1]]
            return '(swz %s)' % ' '.join(var_sx(v.glob, off + c, 1, dyn, frame) for c in comps)
        elif s[0] == 'prop':
            _, fname, k = [x for x in t[1].props if x[0] == s[1]][0]
            ft, o = field(t, fname)
            return '(acc %s %d)' % (var_sx(v.glob, off + o, 1, dyn, frame), k)
        elif s[0] == 'sub':
            afield, k = t[1].sub
            at, o = field(t, afield)
            et, stride = elem(at)
            return '(acc %s %d)' % (var_sx(v.glob, off + o, 1, dyn + [(stride, s[1])], frame), k)
        i += 1
    return var_sx(v.glob, off, size(t), dyn, frame)


def var_sx(glob, off, n, dyn, frame):
    return '(%s %d %d%s)' % ('g' if glob else 'l', off, n,
                             ''.join(' (%d %s)' % (st_, sx_expr(e, frame)) for st_, e in dyn))


def sx_expr(e, frame):
    k = e[0]
    if k == 'lit':
        return '(lit %d)' % e[1]
    if k == 'inp':
        return '(inp %d)' % e[1]
    if k == 'rd':
        return '(rd %s)' % sx_place(e[1], frame)
    if k in ('add', 'sub', 'mul'):
        return '(%s %s %s)' % (k, sx_expr(e[1], frame), sx_expr(e[2], frame))
    if k == 'mod':
        return '(mod %s %d)' % (sx_expr(e[1], frame), e[2])
    if k == 'pinc':
        return '(pinc %s)' % sx_place(e[1], frame)
    if k == 'ppre':
        return '(ppre %s)' % sx_place(e[1], frame)
    if k == 'call':
        fn, args = e[1], list(e[2])
        for i in sorted(fn.defaults):
            if i >= len(args):
                args.append(fn.defaults[i])
        out = []
        for (mode, _), a in zip(fn.params, args):
            if mode == 'in' and a[0] == 'rd':
                # A plain variable read is a place: the borrow meaning binds it by reference.
                out.append('(p %s)' % sx_place(a[1], frame))
            elif mode == 'in' and a[0] != 'pl':
                out.append('(e %s)' % sx_expr(a, frame))
            else:
                out.append('(p %s)' % sx_place(a, frame))
        return '(call %d%s)' % (fn.index, ''.join(' ' + o for o in out))
    raise ValueError(e)


def sx_stmt(s, frame):
    k = s[0]
    if k == 'set':
        return '(set %s %s)' % (sx_place(s[1], frame), sx_expr(s[2], frame))
    if k == 'adds':
        return '(adds %s %s)' % (sx_place(s[1], frame), sx_expr(s[2], frame))
    if k == 'do':
        return '(do %s)' % sx_expr(s[1], frame)
    if k == 'emit':
        return '(emit %s)' % sx_expr(s[1], frame)
    if k == 'ret':
        return '(ret %s)' % sx_expr(s[1], frame)
    raise ValueError(s)


# ============================================================== printing: Slang

def sl_place(p, ctx):
    _, v, sels = p
    out = v.name
    t = v.t
    for s in sels:
        if s[0] == 'f':
            out += '.' + s[1]
            t, _ = field(t, s[1])
        elif s[0] == 'c':
            if t[0] == 'vec' and (len(out) + s[1]) % 2 == 1:
                out += '.' + 'xyzw'[s[1]]
            else:
                out += '[%d]' % s[1]
            t, _ = elem(t)
        elif s[0] == 'i':
            out += '[%s]' % sl_expr(s[1], ctx)
            t, _ = elem(t)
        elif s[0] == 'swz':
            out += '.' + s[1]
        elif s[0] == 'prop':
            out += '.' + s[1]
        elif s[0] == 'sub':
            out += '[%s]' % sl_expr(s[1], ctx)
    return out


def sl_expr(e, ctx):
    k = e[0]
    if k == 'lit':
        return '%du' % e[1]
    if k == 'inp':
        if ctx['form'] == 'comp':
            return 'inBuf[%d]' % e[1]
        return '%du' % ctx['inputs'][e[1]]
    if k == 'rd':
        return sl_place(e[1], ctx)
    if k in ('add', 'sub', 'mul'):
        return '(%s %s %s)' % (sl_expr(e[1], ctx), {'add': '+', 'sub': '-', 'mul': '*'}[k], sl_expr(e[2], ctx))
    if k == 'mod':
        return '(%s %% %du)' % (sl_expr(e[1], ctx), e[2])
    if k == 'pinc':
        return '%s++' % sl_place(e[1], ctx)
    if k == 'ppre':
        return '++%s' % sl_place(e[1], ctx)
    if k == 'call':
        fn, args = e[1], e[2]
        if fn.method_of is not None:
            return '%s.%s(%s)' % (sl_place(args[0], ctx), fn.name, ', '.join(sl_expr(a, ctx) if a[0] != 'pl' else sl_place(a, ctx) for a in args[1:]))
        return '%s(%s)' % (fn.name, ', '.join(sl_expr(a, ctx) if a[0] != 'pl' else sl_place(a, ctx) for a in args))
    if k == 'pl':
        return sl_place(e, ctx)
    raise ValueError(e)


def sl_stmt(s, ctx):
    k = s[0]
    if k == 'set':
        return '%s = %s;' % (sl_place(s[1], ctx), sl_expr(s[2], ctx))
    if k == 'adds':
        return '%s += %s;' % (sl_place(s[1], ctx), sl_expr(s[2], ctx))
    if k == 'do':
        return '%s;' % sl_expr(s[1], ctx)
    if k == 'ret':
        return 'return %s;' % sl_expr(s[1], ctx)
    if k == 'emit':
        if ctx['form'] in ('comp', 'compc'):
            i = ctx['slot']
            ctx['slot'] += 1
            return 'outBuf[%d] = %s;' % (i, sl_expr(s[1], ctx))
        return 'emit(%s);' % sl_expr(s[1], ctx)
    raise ValueError(s)


def sl_fn(fn, ctx, indent=''):
    attr = {'': '', 'noinl': '[noinline] ', 'finl': '[ForceInline] '}[ctx['variant']]
    if fn.mutating:
        attr += '[mutating] '
    ps = fn.params[1:] if fn.method_of is not None else fn.params
    pstr = []
    for i, (mode, v) in enumerate(ps):
        j = i + (1 if fn.method_of is not None else 0)
        m = {'in': '', 'out': 'out ', 'inout': 'inout '}[mode]
        d = ' = %s' % sl_expr(fn.defaults[j], ctx) if j in fn.defaults else ''
        pstr.append(m + decl(v.t, v.name) + d)
    lines = ['%s%s%s %s(%s)' % (indent, attr, 'uint' if fn.ret else 'void', fn.name, ', '.join(pstr)), indent + '{']
    for v in fn.locals:
        lines.append(indent + '    %s;' % decl(v.t, v.name))
    for s in fn.body:
        lines.append(indent + '    ' + sl_stmt(s, ctx))
    lines.append(indent + '}')
    return lines


# ============================================================== programs


class Prog:
    def __init__(self, name, rng):
        self.name, self.rng = name, rng
        self.structs, self.globals, self.fns, self.cases = [], [], [], []
        self.inputs = []
        self.n = 0

    def fresh(self, base):
        self.n += 1
        return '%s%d' % (base, self.n)

    def inp(self, lo=0, hi=9):
        self.inputs.append(self.rng.randint(lo, hi))
        return ('inp', len(self.inputs) - 1)

    def inp_val(self, e):
        return self.inputs[e[1]]

    def gvar(self, t, base='g'):
        v = Var(self.fresh(base), t, glob=True)
        self.globals.append(v)
        return v

    def fn(self, *a, **kw):
        f = Fn(*a, **kw)
        f.name = self.fresh(f.name)
        if f.method_of is not None:
            f.method_of.methods.append(f)
        self.fns.append(f)
        return f

    def struct(self, base, fields):
        s = Struct(self.fresh(base), fields)
        self.structs.append(s)
        return s

    def init_all(self, v, lo=0, hi=9):
        """Statements setting every scalar of `v` from the inputs."""
        return [('set', P(v, *l), self.inp(lo, hi)) for l in leaves(v.t)]

    # ---------------------------------------------------------- layout and printing

    def layout(self):
        off = 0
        for g in self.globals:
            g.base = off
            off += size(g.t)
        self.nglobals = off
        for i, f in enumerate(self.fns):
            f.index = i + 1
            off = 0
            for _, v in f.params:
                v.base = off
                off += size(v.t)
            for v in f.locals:
                v.base = off
                off += size(v.t)
            f.nlocals = off
        off = 0
        for c in self.cases:
            for v in c.locals:
                v.base = off
                off += size(v.t)
        self.main_locals = off

    def sexpr(self):
        self.layout()
        body = [sx_stmt(s, None) for c in self.cases for s in c.body]
        fns = ['(fn %d (params) (body %s))' % (self.main_locals, ' '.join(body))]
        for f in self.fns:
            fns.append('(fn %d (params %s) (body %s))' % (
                f.nlocals, ' '.join('(%s %d)' % (m, size(v.t)) for m, v in f.params),
                ' '.join(sx_stmt(s, None) for s in f.body)))
        return '(prog (globals %d) (inputs %s)\n %s)\n' % (self.nglobals, ' '.join(map(str, self.inputs)), '\n '.join(fns))

    def slang(self, form, variant='', expected=None, targets=ST_TARGETS):
        ctx = {'form': form, 'variant': variant, 'inputs': self.inputs, 'slot': 0}
        out = []
        nout = sum(c.nout for c in self.cases)
        if form in ('comp', 'compc'):
            for t in targets:
                out.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type' % t)
            out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=inBuf' % ' '.join(map(str, self.inputs or [0])))
            out.append('RWStructuredBuffer<uint> inBuf;')
            out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outBuf' % ' '.join(['0'] * max(nout, 1)))
            out.append('RWStructuredBuffer<uint> outBuf;')
        else:
            out.append('[noinline] void emit(uint v) { printf("%u\\n", v); }')
        for g in self.globals:
            out.append('static %s;' % decl(g.t, g.name))
        for s in self.structs:
            out.append('struct %s' % s.name)
            out.append('{')
            for fn_, ft in s.fields:
                out.append('    %s;' % decl(ft, fn_))
            for pname, fname, k in s.props:
                out.append('    property uint %s { get { return %s + %du; } set { %s = newValue - %du; } }' % (pname, fname, k % (1 << 32), fname, k % (1 << 32)))
            if s.sub:
                a, k = s.sub
                out.append('    __subscript(uint i) -> uint { get { return %s[i] + %du; } set { %s[i] = newValue - %du; } }' % (a, k, a, k))
            for m in s.methods:
                out.extend(sl_fn(m, ctx, '    '))
            out.append('}')
        for f in self.fns:
            if f.method_of is None:
                out.extend(sl_fn(f, ctx))
        for i, c in enumerate(self.cases):
            out.append('void case%d()' % i)
            out.append('{')
            for v in c.locals:
                out.append('    %s;' % decl(v.t, v.name))
            for s in c.body:
                out.append('    ' + sl_stmt(s, ctx))
            out.append('}')
        if form in ('comp', 'compc'):
            out.append('[numthreads(1,1,1)]')
            out.append('void computeMain()')
        elif form == 'exe':
            out.append('export __extern_cpp int main()')
        else:
            out.append('void main()')
        out.append('{')
        for i in range(len(self.cases)):
            out.append('    case%d();' % i)
        if form == 'exe':
            out.append('    return 0;')
        out.append('}')
        if expected is not None:
            out.append('// CHECK: type: uint32_t')
            for v in expected:
                out.append('// CHECK-NEXT: {{^}}%d{{$}}' % v)
        return '\n'.join(out) + '\n'


# ============================================================== case templates
#
# Each template adds helper functions (and globals or structs) to the program and returns a Case.
# K values are small random constants so the meanings give different numbers.


def K(rng):
    return rng.randint(2, 9)


def scalar(p, name):
    return Var(p.fresh(name), U())


def t_two_inout(p, rng):
    a, b = Var('a', U()), Var('b', U())
    k1, k2 = K(rng), K(rng)
    f = p.fn('two', [('inout', a), ('inout', b)],
             [('set', P(a), add(rd(P(a)), lit(k1))), ('set', P(b), mul(rd(P(b)), lit(k2)))], ret=False)
    if rng.random() < 0.5:
        x = scalar(p, 'x')
        return Case('two_inout_same_var', 'ub', [x], [('set', P(x), p.inp()), ('do', call(f, P(x), P(x))), ('emit', rd(P(x)))])
    # Two elements of one array whose indices are equal at run time only.
    av, i, j = Var(p.fresh('a'), arr(4, U())), scalar(p, 'i'), scalar(p, 'j')
    body = p.init_all(av)
    iv = p.inp(0, 3)
    jv = p.inp(0, 3) if rng.random() < 0.3 else iv
    body += [('set', P(i), iv), ('set', P(j), jv)]
    body += [('do', call(f, P(av, ('i', rd(P(i)))), P(av, ('i', rd(P(j))))))]
    body += [('emit', rd(P(av, ('c', k)))) for k in range(4)]
    st_ = 'ub' if p.inp_val(iv) == p.inp_val(jv) else 'defined'
    return Case('two_inout_dyn_index', st_, [av, i, j], body)


def t_in_inout(p, rng):
    """Same variable to an `in` and an `inout`; the callee writes the inout, then reads the in."""
    a, b = Var('a', U()), Var('b', U())
    k = K(rng)
    inout_first = rng.random() < 0.5
    params = [('inout', b), ('in', a)] if inout_first else [('in', a), ('inout', b)]
    f = p.fn('ini', params, [('set', P(b), lit(k)), ('ret', add(mul(rd(P(a)), lit(10)), rd(P(b))))])
    y, r = scalar(p, 'y'), scalar(p, 'r')
    return Case('in_and_inout_same_var', 'ub', [y, r],
                [('set', P(y), p.inp()), ('set', P(r), call(f, P(y), P(y))), ('emit', rd(P(r))), ('emit', rd(P(y)))])


def t_out_in(p, rng):
    a, o = Var('a', U()), Var('o', U())
    k = K(rng)
    f = p.fn('outin', [('out', o), ('in', a)], [('set', P(o), lit(k)), ('ret', add(mul(rd(P(a)), lit(10)), rd(P(o))))])
    y, r = scalar(p, 'y'), scalar(p, 'r')
    return Case('out_and_in_same_var', 'ub', [y, r],
                [('set', P(y), p.inp()), ('set', P(r), call(f, P(y), P(y))), ('emit', rd(P(r))), ('emit', rd(P(y)))])


def t_glob_inout(p, rng):
    g = p.gvar(U())
    q = Var('q', U())
    k = K(rng)
    if rng.random() < 0.5:
        body = [('set', P(q), add(rd(P(q)), lit(k))), ('ret', rd(P(g)))]
        shape = 'global_inout_callee_reads_global'
    else:
        body = [('set', P(g), mul(rd(P(g)), lit(k))), ('set', P(q), add(rd(P(q)), lit(1))), ('ret', rd(P(q)))]
        shape = 'global_inout_callee_writes_global'
    f = p.fn('gio', [('inout', q)], body)
    r = scalar(p, 'r')
    c = Case(shape, 'ub', [r], [('set', P(g), p.inp()), ('set', P(r), call(f, P(g))), ('emit', rd(P(r))), ('emit', rd(P(g)))])
    c.uses_global = True
    return c


def t_glob_in(p, rng):
    """A global passed to `in`; the callee writes the global, then reads the parameter."""
    k = K(rng)
    if rng.random() < 0.5:
        g = p.gvar(U())
        q = Var('q', U())
        f = p.fn('gin', [('in', q)], [('set', P(g), add(rd(P(g)), lit(k))), ('ret', rd(P(q)))])
        r = scalar(p, 'r')
        c = Case('global_to_in_callee_writes_global', 'defined', [r],
                 [('set', P(g), p.inp()), ('set', P(r), call(f, P(g))), ('emit', rd(P(r))), ('emit', rd(P(g)))])
    else:
        n = rng.choice([4, 8, 16])
        S = p.struct('Big', [('v', arr(n, U())), ('w', U())])
        g = p.gvar(st(S))
        b = Var('b', st(S))
        j = rng.randrange(n)
        f = p.fn('bigin', [('in', b)], [('set', P(g, ('f', 'v'), ('c', j)), lit(1000 + k)), ('set', P(g, ('f', 'w'), ), lit(k)),
                                        ('ret', add(rd(P(b, ('f', 'v'), ('c', j))), rd(P(b, ('f', 'w')))))])
        r = scalar(p, 'r')
        c = Case('big_global_struct_to_in_callee_writes_global', 'defined', [r],
                 p.init_all(g) + [('set', P(r), call(f, P(g))), ('emit', rd(P(r))), ('emit', rd(P(g, ('f', 'v'), ('c', j))))])
    c.uses_global = True
    return c


def t_big_in_inout(p, rng):
    n = rng.choice([4, 8, 16])
    S = p.struct('Big', [('v', arr(n, U())), ('w', U())])
    b, c_ = Var('b', st(S)), Var('c', st(S))
    j = rng.randrange(n)
    k = K(rng)
    f = p.fn('bigio', [('in', b), ('inout', c_)], [('set', P(c_, ('f', 'v'), ('c', j)), lit(500 + k)),
                                                   ('ret', rd(P(b, ('f', 'v'), ('c', j))))])
    s, r = Var(p.fresh('s'), st(S)), scalar(p, 'r')
    return Case('big_struct_in_and_inout_same_var', 'ub', [s, r],
                p.init_all(s) + [('set', P(r), call(f, P(s), P(s))), ('emit', rd(P(r))), ('emit', rd(P(s, ('f', 'v'), ('c', j))))])


def t_big_inout(p, rng):
    """A large struct or array as inout and as in, no aliasing: the documents fix the answer."""
    n = rng.choice([4, 8, 16, 32])
    S = p.struct('Big', [('v', arr(n, U())), ('w', U())])
    b, c_ = Var('b', st(S)), Var('c', st(S))
    j, j2 = rng.randrange(n), rng.randrange(n)
    k = K(rng)
    f = p.fn('bigok', [('inout', c_), ('in', b)], [
        ('set', P(c_, ('f', 'v'), ('c', j)), add(rd(P(b, ('f', 'v'), ('c', j2))), lit(k))),
        ('set', P(b, ('f', 'w')), lit(7)),
        ('set', P(c_, ('f', 'w')), add(rd(P(c_, ('f', 'w'))), rd(P(b, ('f', 'w'))))),
        ('ret', rd(P(b, ('f', 'v'), ('c', j))))])
    s, t, r = Var(p.fresh('s'), st(S)), Var(p.fresh('t'), st(S)), scalar(p, 'r')
    return Case('big_struct_inout_and_in_distinct', 'defined', [s, t, r],
                p.init_all(s) + p.init_all(t) + [('set', P(r), call(f, P(s), P(t))), ('emit', rd(P(r))),
                                                 ('emit', rd(P(s, ('f', 'v'), ('c', j)))), ('emit', rd(P(s, ('f', 'w')))),
                                                 ('emit', rd(P(t, ('f', 'w'))))])


def t_arr_idx(p, rng):
    """f(a[i], i): the callee changes i through the second inout."""
    n = 4
    x, i = Var('x', U()), Var('i', U())
    k, d = K(rng), rng.randint(1, 3)
    swap = rng.random() < 0.5
    params = [('inout', i), ('inout', x)] if swap else [('inout', x), ('inout', i)]
    f = p.fn('ai', params, [('set', P(i), mod(add(rd(P(i)), lit(d)), n)), ('set', P(x), add(rd(P(x)), lit(k)))], ret=False)
    a, iv = Var(p.fresh('a'), arr(n, U())), scalar(p, 'i')
    ap = P(a, ('i', rd(P(iv))))
    args = (P(iv), ap) if swap else (ap, P(iv))
    body = p.init_all(a) + [('set', P(iv), p.inp(0, n - 1)), ('do', call(f, *args))]
    body += [('emit', rd(P(a, ('c', q)))) for q in range(n)] + [('emit', rd(P(iv)))]
    return Case('array_element_and_its_index_inout', 'index', [a, iv], body)


def t_vec_idx(p, rng):
    x, i = Var('x', U()), Var('i', U())
    k = K(rng)
    kind = rng.choice(['vec', 'matrow', 'matelem'])
    if kind == 'vec':
        v = Var(p.fresh('v'), vec(4))
        tgt = lambda iv: P(v, ('i', rd(P(iv))))
        n = 4
    elif kind == 'matrow':
        v = Var(p.fresh('m'), mat(3, 2))
        x = Var('x', vec(2))
        tgt = lambda iv: P(v, ('i', rd(P(iv))))
        n = 3
    else:
        v = Var(p.fresh('m'), mat(3, 3))
        c = rng.randrange(3)
        tgt = lambda iv: P(v, ('i', rd(P(iv))), ('c', c))
        n = 3
    if kind == 'matrow':
        body_f = [('set', P(i), mod(add(rd(P(i)), lit(1)), n)), ('set', P(x, ('c', 0)), add(rd(P(x, ('c', 0))), lit(k))),
                  ('set', P(x, ('c', 1)), mul(rd(P(x, ('c', 1))), lit(3)))]
    else:
        body_f = [('set', P(i), mod(add(rd(P(i)), lit(1)), n)), ('set', P(x), add(rd(P(x)), lit(k)))]
    f = p.fn('vi', [('inout', x), ('inout', i)], body_f, ret=False)
    iv = scalar(p, 'i')
    body = p.init_all(v) + [('set', P(iv), p.inp(0, n - 1)), ('do', call(f, tgt(iv), P(iv)))]
    body += [('emit', rd(P(v, *l))) for l in leaves(v.t)] + [('emit', rd(P(iv)))]
    return Case('%s_runtime_index_and_index_inout' % {'vec': 'vector_component', 'matrow': 'matrix_row', 'matelem': 'matrix_element'}[kind],
                'index', [v, iv], body)


def t_vec_inout(p, rng):
    """Vector component / runtime component / matrix row / matrix element / array element as inout."""
    k = K(rng)
    kind = rng.choice(['comp', 'vdyn', 'row', 'elem', 'arr'])
    c = Var('c', U())
    if kind == 'row':
        c = Var('c', vec(3))
        body_f = [('set', P(c, ('c', 0)), add(rd(P(c, ('c', 2))), lit(k))), ('set', P(c, ('c', 2)), mul(rd(P(c, ('c', 1))), lit(2)))]
    else:
        body_f = [('set', P(c), add(mul(rd(P(c)), lit(k)), lit(1)))]
    f = p.fn('vc', [('inout', c)], body_f, ret=False)
    i = scalar(p, 'i')
    if kind == 'comp':
        v = Var(p.fresh('v'), vec(4)); tgt = P(v, ('c', rng.randrange(4))); n = 4
    elif kind == 'vdyn':
        v = Var(p.fresh('v'), vec(4)); tgt = P(v, ('i', rd(P(i)))); n = 4
    elif kind == 'row':
        v = Var(p.fresh('m'), mat(2, 3)); tgt = P(v, ('i', rd(P(i)))); n = 2
    elif kind == 'elem':
        v = Var(p.fresh('m'), mat(2, 2)); tgt = P(v, ('i', rd(P(i))), ('c', rng.randrange(2))); n = 2
    else:
        v = Var(p.fresh('a'), arr(5, U())); tgt = P(v, ('i', rd(P(i)))); n = 5
    body = p.init_all(v) + [('set', P(i), p.inp(0, n - 1)), ('do', call(f, tgt))]
    body += [('emit', rd(P(v, *l))) for l in leaves(v.t)]
    return Case('inout_%s' % {'comp': 'vector_component', 'vdyn': 'vector_runtime_component', 'row': 'matrix_runtime_row',
                              'elem': 'matrix_element', 'arr': 'array_runtime_element'}[kind], 'defined', [v, i], body)


def t_swizzle(p, rng):
    k = K(rng)
    v = Var(p.fresh('v'), vec(4))
    if rng.random() < 0.6:
        sw = ''.join(rng.sample('xyzw', rng.choice([2, 3])))
        q = Var('q', vec(len(sw)))
        body_f = [('set', P(q, ('c', 0)), add(rd(P(q, ('c', 1))), lit(k))), ('set', P(q, ('c', 1)), mul(rd(P(q, ('c', 0))), lit(3)))]
        f = p.fn('sw', [('inout', q)], body_f, ret=False)
        body = p.init_all(v) + [('do', call(f, P(v, ('swz', sw))))]
        st_, shape = 'defined', 'inout_swizzle'
    else:
        sw = ''.join(rng.sample('xyzw', 2))
        q, s1 = Var('q', vec(2)), Var('s', U())
        body_f = [('set', P(q, ('c', 0)), add(rd(P(q, ('c', 0))), lit(k))), ('set', P(s1), mul(rd(P(s1)), lit(3))),
                  ('set', P(q, ('c', 1)), add(rd(P(q, ('c', 1))), rd(P(s1))))]
        f = p.fn('swo', [('inout', q), ('inout', s1)], body_f, ret=False)
        body = p.init_all(v) + [('do', call(f, P(v, ('swz', sw)), P(v, ('c', 'xyzw'.index(sw[rng.randrange(2)])))))]
        st_, shape = 'ub', 'inout_swizzle_and_its_component'
    body += [('emit', rd(P(v, ('c', c)))) for c in range(4)]
    return Case(shape, st_, [v], body)


def t_field_struct(p, rng):
    S = p.struct('S', [('x', U()), ('y', U())])
    fx, s = Var('fx', U()), Var('s', st(S))
    k = K(rng)
    f = p.fn('fs', [('inout', fx), ('inout', s)], [('set', P(fx), add(rd(P(fx)), lit(k))), ('set', P(s, ('f', 'x')), mul(rd(P(s, ('f', 'x'))), lit(2))),
                                                    ('set', P(s, ('f', 'y')), rd(P(fx)))], ret=False)
    sv = Var(p.fresh('s'), st(S))
    return Case('struct_field_and_struct_inout', 'ub', [sv], p.init_all(sv) + [('do', call(f, P(sv, ('f', 'x')), P(sv))),
                                                                              ('emit', rd(P(sv, ('f', 'x')))), ('emit', rd(P(sv, ('f', 'y'))))])


def t_out_read(p, rng):
    o = Var('o', U())
    k = K(rng)
    f = p.fn('oread', [('out', o)], [('set', P(o), add(rd(P(o)), lit(k)))], ret=False)
    x = scalar(p, 'x')
    return Case('out_read_before_write', 'undef', [x], [('set', P(x), p.inp()), ('do', call(f, P(x))), ('emit', rd(P(x)))])


def t_assign_self(p, rng):
    q = Var('q', U())
    k = K(rng)
    f = p.fn('asf', [('inout', q)], [('set', P(q), add(rd(P(q)), lit(k))), ('ret', mul(rd(P(q)), lit(2)))])
    x = scalar(p, 'x')
    if rng.random() < 0.5:
        return Case('assign_result_of_call_with_inout_to_same_var', 'defined', [x],
                    [('set', P(x), p.inp()), ('set', P(x), call(f, P(x))), ('emit', rd(P(x)))])
    a = Var('a', U())
    g = p.fn('asg', [('in', a), ('out', q)], [('set', P(q), add(rd(P(a)), lit(k))), ('ret', mul(rd(P(a)), lit(3)))])
    return Case('assign_result_of_call_with_in_and_out_to_same_var', 'ub', [x],
                [('set', P(x), p.inp()), ('set', P(x), call(g, P(x), P(x))), ('emit', rd(P(x)))])


def side_fn(p, rng):
    q = Var('q', U())
    k = K(rng)
    return p.fn('gside', [('inout', q)], [('set', P(q), add(mul(rd(P(q)), lit(2)), lit(k))), ('ret', add(rd(P(q)), lit(1)))])


def t_nested_order(p, rng):
    g = side_fn(p, rng)
    a, b = Var('a', U()), Var('b', U())
    f = p.fn('pair', [('in', a), ('in', b)], [('ret', add(mul(rd(P(a)), lit(100)), rd(P(b))))])
    x, r = scalar(p, 'x'), scalar(p, 'r')
    first = rng.random() < 0.5
    args = (call(g, P(x)), rd(P(x))) if first else (rd(P(x)), call(g, P(x)))
    return Case('nested_call_%s' % ('f(g(x),x)' if first else 'f(x,g(x))'), 'silent', [x, r],
                [('set', P(x), p.inp()), ('set', P(r), call(f, *args)), ('emit', rd(P(r))), ('emit', rd(P(x)))])


def t_binop_order(p, rng):
    g = side_fn(p, rng)
    x, r = scalar(p, 'x'), scalar(p, 'r')
    form = rng.choice(['g(x)+x', 'x+g(x)', 'x*g(x)-x', 'g(x)-x'])
    gx = call(g, P(x))
    e = {'g(x)+x': add(gx, rd(P(x))), 'x+g(x)': add(rd(P(x)), gx), 'x*g(x)-x': sub(mul(rd(P(x)), gx), rd(P(x))),
         'g(x)-x': sub(gx, rd(P(x)))}[form]
    return Case('operands_%s' % form, 'silent', [x, r], [('set', P(x), p.inp()), ('set', P(r), e), ('emit', rd(P(r))), ('emit', rd(P(x)))])


def t_index_assign(p, rng):
    n = 4
    q = Var('q', U())
    gi = p.fn('gidx', [('inout', q)], [('set', P(q), mod(add(rd(P(q)), lit(1)), n)), ('ret', rd(P(q)))])
    q2 = Var('q', U())
    k = K(rng)
    hv = p.fn('hval', [('inout', q2)], [('set', P(q2), mod(add(rd(P(q2)), lit(2)), n)), ('ret', add(rd(P(q2)), lit(10 * k)))])
    a, i = Var(p.fresh('a'), arr(n, U())), scalar(p, 'i')
    body = p.init_all(a) + [('set', P(i), p.inp(0, n - 1)), ('set', P(a, ('i', call(gi, P(i)))), call(hv, P(i)))]
    body += [('emit', rd(P(a, ('c', c)))) for c in range(n)] + [('emit', rd(P(i)))]
    return Case('a[g(i)]=h(i)', 'silent', [a, i], body)


def t_compound(p, rng):
    g = side_fn(p, rng)
    x = scalar(p, 'x')
    if rng.random() < 0.5:
        return Case('x+=g(x)', 'silent', [x], [('set', P(x), p.inp()), ('adds', P(x), call(g, P(x))), ('emit', rd(P(x)))])
    a = Var(p.fresh('a'), arr(4, U()))
    i = scalar(p, 'i')
    q = Var('q', U())
    gi = p.fn('gidx', [('inout', q)], [('set', P(q), mod(add(rd(P(q)), lit(1)), 4)), ('ret', rd(P(q)))])
    body = p.init_all(a) + [('set', P(i), p.inp(0, 3)), ('adds', P(a, ('i', rd(P(i)))), call(gi, P(i)))]
    body += [('emit', rd(P(a, ('c', c)))) for c in range(4)] + [('emit', rd(P(i)))]
    return Case('a[i]+=g(i)', 'silent', [a, i], body)


def t_incr_args(p, rng):
    a, b = Var('a', U()), Var('b', U())
    f = p.fn('pair', [('in', a), ('in', b)], [('ret', add(mul(rd(P(a)), lit(100)), rd(P(b))))])
    x, r = scalar(p, 'x'), scalar(p, 'r')
    form = rng.choice(['f(x++,x)', 'f(++x,x)', 'f(x,x++)', 'f(x++,x++)'])
    args = {'f(x++,x)': (('pinc', P(x)), rd(P(x))), 'f(++x,x)': (('ppre', P(x)), rd(P(x))),
            'f(x,x++)': (rd(P(x)), ('pinc', P(x))), 'f(x++,x++)': (('pinc', P(x)), ('pinc', P(x)))}[form]
    return Case('increments_%s' % form, 'silent', [x, r], [('set', P(x), p.inp()), ('set', P(r), call(f, *args)), ('emit', rd(P(r))), ('emit', rd(P(x)))])


def t_mutating(p, rng):
    S = p.struct('S', [('x', U()), ('y', U())])
    this, q = Var('this', st(S)), Var('q', U())
    k = K(rng)
    m = p.fn('m', [('inout', this), ('inout', q)], [('set', P(this, ('f', 'x')), add(rd(P(this, ('f', 'x'))), lit(k))),
                                                    ('set', P(q), add(mul(rd(P(q)), lit(2)), rd(P(this, ('f', 'x'))))),
                                                    ('ret', rd(P(this, ('f', 'y'))))], method_of=S, mutating=True)
    s, r = Var(p.fresh('s'), st(S)), scalar(p, 'r')
    fld = rng.choice(['x', 'y'])
    body = p.init_all(s) + [('set', P(r), call(m, P(s), P(s, ('f', fld)))), ('emit', rd(P(r))), ('emit', rd(P(s, ('f', 'x')))), ('emit', rd(P(s, ('f', 'y'))))]
    # Both overlap `this`; with `y` the method reads y but never writes it through `this`.
    return Case('mutating_method_with_this.%s_inout' % fld, 'ub', [s, r], body)


def t_prop(p, rng):
    S = p.struct('S', [('x', U()), ('a', arr(4, U()))])
    kp, ks = rng.randint(1, 5), rng.randint(1, 5)
    S.props.append(('p', 'x', kp))
    S.sub = ('a', ks)
    q = Var('q', U())
    k = K(rng)
    f = p.fn('acc', [('inout', q)], [('set', P(q), add(mul(rd(P(q)), lit(k)), lit(1)))], ret=False)
    s, i = Var(p.fresh('s'), st(S)), scalar(p, 'i')
    kind = rng.choice(['prop', 'sub', 'prop_field', 'sub_idx'])
    body = p.init_all(s) + [('set', P(i), p.inp(0, 3))]
    if kind == 'prop':
        body.append(('do', call(f, P(s, ('prop', 'p')))))
        st_ = 'defined'
    elif kind == 'sub':
        body.append(('do', call(f, P(s, ('sub', rd(P(i)))))))
        st_ = 'defined'
    elif kind == 'prop_field':
        q2 = Var('r', U())
        g = p.fn('acc2', [('inout', q), ('inout', q2)], [('set', P(q2), mul(rd(P(q2)), lit(3))), ('set', P(q), add(rd(P(q)), rd(P(q2))))], ret=False)
        body.append(('do', call(g, P(s, ('prop', 'p')), P(s, ('f', 'x')))))
        st_ = 'ub'
    else:
        q2 = Var('j', U())
        g = p.fn('acc3', [('inout', q), ('inout', q2)], [('set', P(q2), mod(add(rd(P(q2)), lit(1)), 4)), ('set', P(q), add(rd(P(q)), lit(k)))], ret=False)
        body.append(('do', call(g, P(s, ('sub', rd(P(i)))), P(i))))
        st_ = 'index'
    body += [('emit', rd(P(s, *l))) for l in leaves(s.t)] + [('emit', rd(P(i)))]
    return Case({'prop': 'property_inout', 'sub': 'subscript_inout', 'prop_field': 'property_and_its_field_inout',
                 'sub_idx': 'subscript_and_its_index_inout'}[kind], st_, [s, i], body)


def t_in_modify(p, rng):
    k = K(rng)
    if rng.random() < 0.5:
        q = Var('q', U())
        f = p.fn('inm', [('in', q)], [('set', P(q), add(rd(P(q)), lit(k))), ('ret', mul(rd(P(q)), lit(2)))])
        x, r = scalar(p, 'x'), scalar(p, 'r')
        return Case('modify_in_param', 'defined', [x, r], [('set', P(x), p.inp()), ('set', P(r), call(f, P(x))), ('emit', rd(P(r))), ('emit', rd(P(x)))])
    n = rng.choice([4, 16, 32])
    b = Var('b', arr(n, U()))
    j = rng.randrange(n)
    f = p.fn('inma', [('in', b)], [('set', P(b, ('c', j)), add(rd(P(b, ('c', j))), lit(k))), ('ret', rd(P(b, ('c', j))))])
    a, r = Var(p.fresh('a'), arr(n, U())), scalar(p, 'r')
    return Case('modify_in_array_param', 'defined', [a, r], p.init_all(a) + [('set', P(r), call(f, P(a))), ('emit', rd(P(r))), ('emit', rd(P(a, ('c', j))))])


def t_default_arg(p, rng):
    g = p.gvar(U())
    k = K(rng)
    bump = p.fn('bump', [], [('set', P(g), add(mul(rd(P(g)), lit(2)), lit(k))), ('ret', rd(P(g)))])
    x, r = scalar(p, 'x'), scalar(p, 'r')
    if rng.random() < 0.5:
        q, d = Var('q', U()), Var('d', U())
        f = p.fn('defa', [('inout', q), ('in', d)], [('set', P(q), add(rd(P(q)), rd(P(d)))), ('ret', rd(P(q)))], defaults={1: call(bump)})
        c = Case('default_arg_with_side_effect', 'defined', [x, r], [('set', P(g), p.inp()), ('set', P(x), p.inp()), ('set', P(r), call(f, P(x))),
                                                                    ('emit', rd(P(r))), ('emit', rd(P(x))), ('emit', rd(P(g)))])
    else:
        a, d = Var('a', U()), Var('d', U())
        f = p.fn('defb', [('in', a), ('in', d)], [('ret', add(mul(rd(P(a)), lit(100)), rd(P(d))))], defaults={1: call(bump)})
        c = Case('default_arg_side_effect_and_global_argument', 'silent', [x, r], [('set', P(g), p.inp()), ('set', P(r), call(f, rd(P(g)))),
                                                                                   ('emit', rd(P(r))), ('emit', rd(P(g)))])
    c.uses_global = True
    return c


def t_random(p, rng):
    """Random callee with in/out/inout parameters of mixed types, called on distinct places."""
    types = [U(), U(), vec(2), vec(3), arr(3, U()), mat(2, 2)]
    nparams = rng.randint(2, 4)
    params = []
    for k in range(nparams):
        params.append((rng.choice(['in', 'out', 'inout', 'inout']), Var('p%d' % k, rng.choice(types))))
    def scal(v):
        return [P(v, *l) for l in leaves(v.t)]
    readable = [pl for m, v in params if m != 'out' for pl in scal(v)]
    body = []
    written = set()
    # Every out scalar is written first, from readable scalars or literals.
    for m, v in params:
        if m == 'out':
            for pl in scal(v):
                src = rng.choice(readable) if readable and rng.random() < 0.7 else None
                body.append(('set', pl, add(rd(src), lit(K(rng))) if src else lit(K(rng))))
                readable.append(pl)
    for _ in range(rng.randint(1, 4)):
        tgt = rng.choice([pl for _, v in params for pl in scal(v)])
        a, b = rng.choice(readable), rng.choice(readable)
        body.append(('set', tgt, rng.choice([add, mul, sub])(rd(a), add(rd(b), lit(K(rng))))))
    body.append(('ret', add(rd(rng.choice(readable)), lit(1))))
    f = p.fn('rnd', params, body)
    # Caller: one distinct local per parameter.
    locs = [Var(p.fresh('v'), v.t) for _, v in params]
    cb = []
    for lv in locs:
        cb += p.init_all(lv)
    r = scalar(p, 'r')
    cb.append(('set', P(r), call(f, *[P(lv) for lv in locs])))
    cb.append(('emit', rd(P(r))))
    for (m, _), lv in zip(params, locs):
        cb += [('emit', rd(P(lv, *l))) for l in leaves(lv.t)]
    return Case('random_distinct_places', 'defined', locs + [r], cb)


TEMPLATES = [t_two_inout, t_in_inout, t_out_in, t_glob_inout, t_glob_in, t_big_in_inout, t_big_inout, t_arr_idx,
             t_vec_idx, t_vec_inout, t_swizzle, t_field_struct, t_out_read, t_assign_self, t_nested_order,
             t_binop_order, t_index_assign, t_compound, t_incr_args, t_mutating, t_prop, t_in_modify,
             t_default_arg, t_random, t_random]


def make_prog(name, seed, ncases, only=None, globals_ok=True):
    rng = random.Random('%s-%d' % (name, seed))
    p = Prog(name, rng)
    tl = [t for t in TEMPLATES if (only is None or t.__name__ in only)]
    if not globals_ok:
        tl = [t for t in tl if t not in (t_glob_inout, t_glob_in, t_default_arg)]
    for _ in range(ncases):
        c = rng.choice(tl)(p, rng)
        c.nout = sum(1 for s in c.body if s[0] == 'emit')
        p.cases.append(c)
    return p


# ============================================================== oracle and files


def run_oracle(sx):
    pr = subprocess.run([ORACLE], input=sx.encode(), capture_output=True, timeout=60)
    if pr.returncode != 0:
        raise RuntimeError('oracle: ' + pr.stderr.decode())
    res = {}
    for line in pr.stdout.decode().splitlines():
        parts = line.split()
        if len(parts) > 1 and parts[1] == 'error':
            res[parts[0]] = 'error ' + ' '.join(parts[2:])
        else:
            res[parts[0]] = [int(x) for x in parts[1:]]
    return res


def write_prog(p, d):
    sx = p.sexpr()
    orc = run_oracle(sx)
    exp = orc[REF_MEANING]
    if isinstance(exp, str):
        raise RuntimeError('%s: oracle %s' % (p.name, exp))
    files = {'sx': sx, 'exe.slang': p.slang('exe')}
    if not any(c.uses_global for c in p.cases):
        files['main.slang'] = p.slang('main')
    for v in VARIANTS:
        sfx = '.' + v if v else ''
        files['comp%s.slang' % sfx] = p.slang('comp', v, exp)
        files['compc%s.slang' % sfx] = p.slang('compc', v, exp)
    for k, v in files.items():
        with open(os.path.join(d, '%s.%s' % (p.name, k)), 'w') as f:
            f.write(v)
    cases, o = [], 0
    for i, c in enumerate(p.cases):
        cases.append({'i': i, 'shape': c.shape, 'status': c.status, 'lo': o, 'hi': o + c.nout,
                      'global': c.uses_global})
        o += c.nout
    meta = {'name': p.name, 'cases': cases, 'oracle': orc, 'expected': exp, 'inputs': p.inputs}
    with open(os.path.join(d, p.name + '.json'), 'w') as f:
        json.dump(meta, f)
    return meta


def cmd_gen(a):
    os.makedirs(a.dir, exist_ok=True)
    for k in range(a.count):
        name = 'p%d_%03d' % (a.seed, k)
        # Every third program avoids globals so slangi can run it.
        p = make_prog(name, a.seed, a.cases, only=a.only.split(',') if a.only else None, globals_ok=(k % 3 != 0))
        write_prog(p, a.dir)
    print('wrote %d programs to %s' % (a.count, a.dir))


# ============================================================== runners


def sh(cmd, timeout=300, env=None, cwd=None):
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


def nums(text):
    return [int(x) for x in re.findall(r'^\s*(-?\d+)\s*$', text, re.M)]


def first_error(text):
    for pat in (r'VM [^\n]*', r'Assertion[^\n]*', r'error\[?E?\d*\]?[^\n]*', r'Segmentation[^\n]*', r'internal error[^\n]*',
                r'[^\n]*VUID[^\n]*', r'[^\n]*invalid[^\n]*'):
        m = re.search(pat, text, re.I)
        if m:
            return m.group(0)[:220]
    return text.strip()[-220:]


def with_release_asserts(cmd, res, **kw):
    """Debug-build asserts: run again with SLANG_ASSERT=release-assert-only and record both."""
    if 'assert' in (res.get('msg') or '').lower() or 'E99999' in (res.get('msg') or ''):
        rc, out, err, _ = sh(cmd, env={'SLANG_ASSERT': 'release-assert-only'}, **kw)
        res['release_assert_only'] = {'rc': rc, 'msg': first_error(out + err) if rc != 0 else 'ok'}
    return res


def r_slangi(d, n):
    f = os.path.join(d, n + '.main.slang')
    if not os.path.exists(f):
        return {'status': 'skip', 'msg': 'program uses globals'}
    cmd = [BIN + '/slangi', f]
    rc, out, err, _ = sh(cmd)
    if rc != 0:
        # Cases before the failing statement still printed their values.
        return with_release_asserts(cmd, {'status': 'partial', 'msg': first_error(out + err), 'out': nums(out)})
    return {'status': 'ok', 'out': nums(out)}


def r_exe(d, n):
    f = os.path.join(d, n + '.exe.slang')
    exe = os.path.join(d, n + '.exe')
    cmd = [BIN + '/slangc', f, '-target', 'exe', '-o', exe]
    rc, out, err, _ = sh(cmd)
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)})
    rc, out, err, _ = sh([exe])
    os.remove(exe)
    if rc != 0:
        return {'status': 'error', 'msg': 'exit %s %s' % (rc, err[-200:])}
    return {'status': 'ok', 'out': nums(out)}


def r_metal(d, n, variant=''):
    sfx = '.' + variant if variant else ''
    f = os.path.join(d, '%s.comp%s.slang' % (n, sfx))
    mf = os.path.join(d, '%s%s.metal' % (n, sfx))
    cmd = [BIN + '/slangc', f, '-target', 'metal', '-entry', 'computeMain', '-stage', 'compute', '-o', mf]
    rc, out, err, _ = sh(cmd)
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
    if rc != 0:
        return {'status': 'error', 'msg': first_error(out + err)}
    obuf = [v for k, v in bufs.items() if k.startswith('outBuf')][0]
    m = re.search(r'^buffer\(%d\):([^\n]*)' % obuf, out, re.M)
    if not m:
        return {'status': 'error', 'msg': 'no output buffer'}
    return {'status': 'ok', 'out': [int(x) % (1 << 32) for x in m.group(1).split()]}


def r_compile(d, n, target):
    f = os.path.join(d, n + '.comp.slang')
    o = os.path.join(d, '%s.%s' % (n, {'hlsl': 'hlsl', 'wgsl': 'wgsl', 'glsl': 'glsl', 'spirv': 'spv'}[target]))
    cmd = [BIN + '/slangc', f, '-target', target, '-entry', 'computeMain', '-stage', 'compute', '-o', o]
    rc, out, err, _ = sh(cmd, env={'SLANG_RUN_SPIRV_VALIDATION': '1'})
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)}, )
    res = {'status': 'compiled'}
    if target == 'hlsl' and shutil.which('dxc'):
        rc, out, err, _ = sh(['dxc', '-T', 'cs_6_2', '-E', 'computeMain', '-HV', '2021', o, '-Fo', o + '.dxil'])
        res['dxc'] = 'ok' if rc == 0 else first_error(out + err)
        if os.path.exists(o + '.dxil'):
            os.remove(o + '.dxil')
    if target == 'glsl' and shutil.which('glslangValidator'):
        rc, out, err, _ = sh(['glslangValidator', '-S', 'comp', '--target-env', 'vulkan1.2', o, '-o', o + '.spv'])
        res['glslang'] = 'ok' if rc == 0 else first_error(out + err)
        if os.path.exists(o + '.spv'):
            os.remove(o + '.spv')
    return res


LOCAL = {
    'slangi': r_slangi,
    'exe': r_exe,
    'metal': lambda d, n: r_metal(d, n),
    'metal.noinl': lambda d, n: r_metal(d, n, 'noinl'),
    'metal.finl': lambda d, n: r_metal(d, n, 'finl'),
    'hlsl': lambda d, n: r_compile(d, n, 'hlsl'),
    'wgsl': lambda d, n: r_compile(d, n, 'wgsl'),
    'glsl': lambda d, n: r_compile(d, n, 'glsl'),
    'spirv': lambda d, n: r_compile(d, n, 'spirv'),
}


def st_keys():
    for form, pre in (('comp', 'st'), ('compc', 'stc')):
        for v in VARIANTS:
            for t in ST_TARGETS:
                yield form, v, t, '%s%s-%s' % (pre, '.' + v if v else '', t)


def actual_result(path):
    txt = open(path, errors='replace').read()
    if not txt.startswith('type:'):
        other = path[:-4]
        txt2 = open(other, errors='replace').read() if os.path.exists(other) else ''
        return {'status': 'error', 'msg': first_error(txt + txt2)}
    return {'status': 'ok', 'out': nums(txt)}


def run_slang_test_prog(d, n):
    """Run the 18 slang-test cells of one program in their own folder and slang-test process.

    slang-test stops scheduling after 32 consecutive failures, and a failure is also any
    compiler warning (E30051 for aliased arguments), so programs are run one at a time.
    """
    sub = os.path.basename(os.path.abspath(d))
    td = os.path.join(TESTDIR, '%s_%s' % (sub, n))
    if os.path.exists(td):
        shutil.rmtree(td)
    os.makedirs(td)
    for form in ('comp', 'compc'):
        for v in VARIANTS:
            sfx = '.' + v if v else ''
            shutil.copy(os.path.join(d, '%s.%s%s.slang' % (n, form, sfx)),
                        os.path.join(td, '%s_%s%s.slang' % (n, form, '_' + v if v else '')))
    rel = os.path.relpath(td, REPO)
    rc, out, err, t = sh([BIN + '/slang-test', '-server-count', '2', rel + '/'], timeout=3600, cwd=REPO)
    log = out + err
    with open(os.path.join(d, n + '.slang-test.log'), 'w') as fh:
        fh.write(log)
    meta = json.load(open(os.path.join(d, n + '.json')))
    results = {}
    for form, v, tg, key in st_keys():
        i = ST_TARGETS.index(tg)
        base = '%s/%s_%s%s.slang' % (rel, n, form, '_' + v if v else '')
        tname = base if i == 0 else '%s.%d' % (base, i)
        full = "'%s (%s)'" % (tname, tg)
        if re.search(r'^passed test: ' + re.escape(full), log, re.M):
            results[key] = {'status': 'ok', 'out': meta['expected']}
            continue
        act = os.path.join(REPO, '%s%s.%s.actual.txt' % (base, '' if i == 0 else '.%d' % i, tg))
        if os.path.exists(act):
            results[key] = actual_result(act)
            continue
        if re.search(r'ignored test: ' + re.escape(full), log):
            results[key] = {'status': 'skip', 'msg': 'ignored'}
            continue
        if 'Stopped scheduling' in log:
            results[key] = {'status': 'error', 'msg': 'slang-test stopped scheduling'}
            continue
        results[key] = {'status': 'error', 'msg': 'no result'}
    shutil.rmtree(td)
    return results


def run_one_st(d, n, key, extra=()):
    """Re-run one slang-test cell alone (to get its own error text)."""
    form, v, tg = None, None, None
    for f_, v_, t_, k_ in st_keys():
        if k_ == key:
            form, v, tg = f_, v_, t_
    src = open(os.path.join(d, '%s.%s%s.slang' % (n, form, '.' + v if v else ''))).read()
    src = re.sub(r'^//TEST:COMPARE_COMPUTE\(targets=\w+,', '//TEST:COMPARE_COMPUTE(targets=%s,' % tg, src, count=1, flags=re.M)
    src = re.sub(r'^//TEST:COMPARE_COMPUTE\(targets=(?!%s,).*\n' % tg, '', src, flags=re.M)
    if extra:
        src = src.replace('-output-using-type', '-output-using-type ' + ' '.join(extra), 1)
    td = os.path.join(TESTDIR, 'one_%s_%s' % (n, key.replace('.', '_')))
    os.makedirs(td, exist_ok=True)
    f = os.path.join(td, 't.slang')
    open(f, 'w').write(src)
    rel = os.path.relpath(f, REPO)
    rc, out, err, _ = sh([BIN + '/slang-test', rel], timeout=600, cwd=REPO)
    meta = json.load(open(os.path.join(d, n + '.json')))
    if re.search(r'^passed test', out + err, re.M):
        res = {'status': 'ok', 'out': meta['expected']}
    elif os.path.exists(f + '.%s.actual.txt' % tg):
        res = actual_result(f + '.%s.actual.txt' % tg)
        if res['status'] == 'error':
            res['msg'] = first_error(out + err) if res['msg'].startswith('no result') else res['msg']
    else:
        res = {'status': 'error', 'msg': first_error(out + err)}
    shutil.rmtree(td)
    return res


def cmd_run(a):
    d = a.dir
    names = sorted(os.path.basename(p)[:-5] for p in glob.glob(os.path.join(d, 'p*.json')))
    rpath = os.path.join(d, 'results.json')
    results = json.load(open(rpath)) if os.path.exists(rpath) else {}
    runners = a.runners.split(',')
    tasks = [(n, r) for n in names for r in runners if r in LOCAL and r not in results.get(n, {})]
    with cf.ThreadPoolExecutor(a.jobs) as pool:
        futs = {pool.submit(LOCAL[r], d, n): (n, r) for n, r in tasks}
        for fu in cf.as_completed(futs):
            n, r = futs[fu]
            try:
                results.setdefault(n, {})[r] = fu.result()
            except Exception as e:
                results.setdefault(n, {})[r] = {'status': 'harness', 'msg': repr(e)[:200]}
    if 'st' in runners:
        todo = [n for n in names if 'st-cpu' not in results.get(n, {})]
        with cf.ThreadPoolExecutor(max(1, a.jobs // 2)) as pool:
            futs = {pool.submit(run_slang_test_prog, d, n): n for n in todo}
            done = 0
            for fu in cf.as_completed(futs):
                n = futs[fu]
                try:
                    results.setdefault(n, {}).update(fu.result())
                except Exception as e:
                    results.setdefault(n, {})['st-cpu'] = {'status': 'harness', 'msg': repr(e)[:200]}
                done += 1
                if done % 20 == 0:
                    json.dump(results, open(rpath, 'w'), indent=1)
        # Errors are re-run alone so their message is their own.
        for n in todo:
            for _, _, _, key in st_keys():
                res = results[n].get(key)
                if res and res['status'] == 'error':
                    again = run_one_st(d, n, key)
                    if again['status'] == 'error' and key.endswith('vk') and 'redefinition' in again.get('msg', ''):
                        g0 = run_one_st(d, n, key, ('-g0',))
                        g0['note'] = 'with -g0; default: ' + again['msg']
                        again = g0
                    again['batch'] = res.get('msg')
                    results[n][key] = again
    json.dump(results, open(rpath, 'w'), indent=1)
    print('results in', rpath)


# ============================================================== classification


def meanings_matching(orc, lo, hi, out):
    m = []
    for name, v in orc.items():
        if isinstance(v, list) and len(v) >= hi and v[lo:hi] == out:
            m.append(name)
    return m


def klass(ms):
    ks = sorted({x.split('/')[0] for x in ms})
    if not ks:
        return 'neither'
    orders = {x.split('/')[1] for x in ms}
    label = '+'.join(ks)
    if orders == {'lr'}:
        label += ' (left-to-right)'
    elif orders == {'rl'}:
        label += ' (right-to-left)'
    return label


COMPILE_ONLY = ('hlsl', 'wgsl', 'glsl', 'spirv')


def classify_prog(meta, res):
    """Per case and runner: (class, matching meanings, observed) or (status, msg)."""
    out = {}
    for c in meta['cases']:
        for r, v in res.items():
            if v.get('status') not in ('ok', 'partial'):
                out[(c['i'], r)] = (v.get('status'), v.get('msg', ''), None)
                continue
            obs = v['out'][c['lo']:c['hi']]
            if len(v['out']) < c['hi']:
                out[(c['i'], r)] = ('short', 'output has %d values; %s' % (len(v['out']), v.get('msg', '')), None)
                continue
            ms = meanings_matching(meta['oracle'], c['lo'], c['hi'], obs)
            out[(c['i'], r)] = (klass(ms), ms, obs)
    return out


def case_view(meta, c):
    """The distinct answers the oracle gives for one case, with the meanings giving each."""
    ans = {}
    for name, v in meta['oracle'].items():
        if isinstance(v, list):
            ans.setdefault(tuple(v[c['lo']:c['hi']]), []).append(name)
    return ans


def cmd_report(a):
    d = a.dir
    results = json.load(open(os.path.join(d, 'results.json')))
    rows = []
    per_runner = {}
    findings = []
    for n in sorted(results):
        meta = json.load(open(os.path.join(d, n + '.json')))
        cl = classify_prog(meta, results[n])
        for c in meta['cases']:
            answers = case_view(meta, c)
            exp = meta['expected'][c['lo']:c['hi']]
            obs_by_runner = {}
            for (ci, r), (k, ms, obs) in cl.items():
                if ci != c['i']:
                    continue
                pr = per_runner.setdefault(r, {})
                key = '%s/%s' % (c['status'], k)
                pr[key] = pr.get(key, 0) + 1
                obs_by_runner[r] = (k, ms, obs)
            distinct = {tuple(o[2]) for o in obs_by_runner.values() if o[2] is not None and o[0] not in ('short',)}
            row = {'prog': n, 'case': c['i'], 'shape': c['shape'], 'status': c['status'],
                   'oracle_answers': {str(list(k)): v for k, v in answers.items()},
                   'runners': {r: {'class': o[0], 'meanings': o[1] if isinstance(o[1], list) else [], 'msg': o[1] if not isinstance(o[1], list) else '',
                                   'out': o[2]} for r, o in obs_by_runner.items()}}
            rows.append(row)
            bad = []
            if c['status'] == 'defined':
                for r, o in obs_by_runner.items():
                    if o[2] is not None and list(o[2]) != exp and o[0] != 'short':
                        bad.append(r)
            if bad or len(distinct) > 1:
                findings.append(row)
    summ = {'runners': per_runner, 'cases': len(rows), 'flagged': len(findings)}
    print(json.dumps(summ, indent=1, sort_keys=True))
    # Per shape: how each runner's answers fall into the classes (values dropped).
    pat = {}
    for row in rows:
        for r, o in row['runners'].items():
            if r in COMPILE_ONLY:
                continue
            lab = o['class'] if o['out'] is not None else ('slangi-error' if r == 'slangi' else 'error')
            if lab.startswith('short') or 'uses globals' in str(o['msg']):
                lab = 'not run'
            d_ = pat.setdefault((row['shape'], row['status']), {}).setdefault(r, {})
            d_[lab] = d_.get(lab, 0) + 1
    for (shape, status), rs in sorted(pat.items(), key=lambda kv: (kv[0][1], kv[0][0])):
        n = max(sum(v.values()) for v in rs.values())
        groups = {}
        for r, d_ in rs.items():
            key = ', '.join('%s %d' % (k, v) for k, v in sorted(d_.items(), key=lambda kv: -kv[1]))
            groups.setdefault(key, []).append(r)
        print('%-52s %-8s cases=%d' % (shape, status, n))
        for k, v in sorted(groups.items(), key=lambda kv: -len(kv[1])):
            print('      %-60s %s' % (k, ','.join(sorted(v))))
    if a.json:
        json.dump({'summary': summ, 'flagged': findings, 'rows': rows}, open(a.json, 'w'), indent=1)


def cmd_shrink(a):
    """Rebuild one case alone (same seed stream), keeping only the emits that disagree."""
    meta = json.load(open(os.path.join(a.dir, a.prog + '.json')))
    seed = int(a.prog[1:].split('_')[0])
    k = int(a.prog.split('_')[1])
    p = make_prog(a.prog, seed, len(meta['cases']), globals_ok=(k % 3 != 0))
    c = p.cases[a.case]
    p.cases = [c]
    out = os.path.join(SCRATCH, 'repro')
    os.makedirs(out, exist_ok=True)
    name = '%s_c%d' % (a.prog, a.case)
    p.name = name
    meta2 = write_prog(p, out)
    print(json.dumps(meta2['oracle']))
    r = a.runner
    if r in LOCAL:
        print(r, LOCAL[r](out, name))
    else:
        print(r, run_one_st(out, name, r))


# ============================================================== what must be rejected

REJECT = {
    'out_not_written_on_every_path': '''
void f(out uint o, uint c) { if (c > 0u) o = 1u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { uint x = 5u; f(x, outBuf[1]); outBuf[0] = x; }
''',
    'out_never_written': '''
void f(out uint o) { }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { uint x = 5u; f(x); outBuf[0] = x; }
''',
    'duplicated_swizzle_to_inout': '''
void f(inout uint2 v) { v.x = v.x + 1u; v.y = v.y + 2u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { uint3 v = uint3(1u,2u,3u); f(v.xx); outBuf[0] = v.x; }
''',
    'duplicated_swizzle_to_out': '''
void f(out uint2 v) { v = uint2(1u, 2u); }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { uint3 v = uint3(1u,2u,3u); f(v.zz); outBuf[0] = v.z; }
''',
    'constant_to_inout': '''
void f(inout uint v) { v = v + 1u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { f(5u); outBuf[0] = 1u; }
''',
    'temporary_to_inout': '''
void f(inout uint v) { v = v + 1u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { uint x = 1u; f(x + 1u); outBuf[0] = x; }
''',
    'call_result_to_out': '''
void f(out uint v) { v = 1u; }
uint g() { return 3u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { f(g()); outBuf[0] = 1u; }
''',
    'let_to_inout': '''
void f(inout uint v) { v = v + 1u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { let x = outBuf[1]; f(x); outBuf[0] = x; }
''',
    'static_const_to_inout': '''
static const uint C = 4u;
void f(inout uint v) { v = v + 1u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { f(C); outBuf[0] = C; }
''',
    'getter_only_property_to_inout': '''
struct S { uint x; property uint p { get { return x; } } }
void f(inout uint v) { v = v + 1u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { S s; s.x = 1u; f(s.p); outBuf[0] = s.x; }
''',
    'getter_only_subscript_to_inout': '''
struct S { uint a[2]; __subscript(uint i) -> uint { get { return a[i]; } } }
void f(inout uint v) { v = v + 1u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { S s; s.a[0] = 1u; s.a[1] = 2u; f(s[1]); outBuf[0] = s.a[1]; }
''',
    'non_mutating_method_receiver_field_to_inout': '''
void bump(inout uint q) { q = q + 1u; }
struct S { uint x; uint m() { bump(x); return x; } }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { S s; s.x = 2u; outBuf[0] = s.m(); }
''',
    'in_param_of_readonly_buffer_element_to_inout': '''
void f(inout uint v) { v = v + 1u; }
StructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { f(inBuf[0]); outBuf[0] = 1u; }
''',
    'same_var_two_inout_warning': '''
void f(inout uint a, inout uint b) { a = a + 1u; b = b + 2u; }
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)] void computeMain() { uint x = 1u; f(x, x); outBuf[0] = x; }
''',
}


def cmd_reject(a):
    d = a.dir
    os.makedirs(d, exist_ok=True)
    rows = {}
    for name, src in REJECT.items():
        f = os.path.join(d, 'rej_%s.slang' % name)
        open(f, 'w').write(src.lstrip())
        row = {}
        for tg in ('spirv', 'hlsl', 'cpp'):
            cmd = [BIN + '/slangc', f, '-target', tg, '-entry', 'computeMain', '-stage', 'compute', '-o', f + '.' + tg]
            rc, out, err, _ = sh(cmd, env={'SLANG_RUN_SPIRV_VALIDATION': '1'})
            diag = sorted(set(re.findall(r'(error|warning)\[(E\d+)\]: ([^\n]*)', out + err)))
            row[tg] = {'rc': rc, 'diag': [' '.join(x) for x in diag][:4]}
            if rc != 0 and not diag:
                row[tg]['msg'] = first_error(out + err)
            if os.path.exists(f + '.' + tg):
                os.remove(f + '.' + tg)
        rows[name] = row
        print(name)
        for tg, v in row.items():
            print('   %-6s rc=%s %s %s' % (tg, v['rc'], '; '.join(v['diag']), v.get('msg', '')))
    json.dump(rows, open(os.path.join(d, 'reject.json'), 'w'), indent=1)


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd', required=True)
    g = sp.add_parser('gen')
    g.add_argument('dir')
    g.add_argument('--seed', type=int, default=1)
    g.add_argument('--count', type=int, default=20)
    g.add_argument('--cases', type=int, default=5)
    g.add_argument('--only', default='')
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=4)
    r.add_argument('--runners', default='slangi,exe,metal,metal.noinl,metal.finl,hlsl,wgsl,glsl,spirv,st')
    rp = sp.add_parser('report')
    rp.add_argument('dir')
    rp.add_argument('--json')
    s = sp.add_parser('shrink')
    s.add_argument('dir')
    s.add_argument('prog')
    s.add_argument('case', type=int)
    s.add_argument('runner')
    rj = sp.add_parser('reject')
    rj.add_argument('dir')
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'report': cmd_report, 'shrink': cmd_shrink, 'reject': cmd_reject}[a.cmd](a)


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Differential harness for lambdas, function objects and the `slang.functional` module.

Every generated program has a description in the input language of `lambda-oracle`
(formal/LambdaOracle.lean, model formal/Slang/Lambda/Model.lean) and is rendered as Slang in
four forms:

  NAME.main.slang   `void main()` printing through `emit`        -> slangi
  NAME.exe.slang    `export __extern_cpp int main()`             -> slangc -target exe, run
  NAME.comp.slang   compute shader, inputs read from a buffer    -> slang-test cpu/llvm/vk,
                                                                    Metal (mtlrun), compile-only
                                                                    hlsl+dxc, glsl+glslang,
                                                                    spirv (validated), wgsl
  NAME.compc.slang  compute shader, the inputs as literals       -> slang-test cpu/llvm/vk

The build's serialized `slang.functional` module is older than the source (see the report),
so each run directory gets a copy of source/standard-modules/functional/functional.slang as
`slang/functional.slang` next to the program; the import finds it there. slangi has no
`-experimental-feature` option, so its copy has the `[ExperimentalModule]` line removed.

Usage (from the repository root, `python3 -I formal/tools/lambda_diff.py ...`):
  gen    DIR --seed S --count N
  run    DIR [--jobs 4] [--runners slangi,exe,st,metal,hlsl,glsl,spirv,wgsl]
  shrink DIR NAME RUNNER     (drops feature blocks while the disagreement stays)
  report DIR [--json OUT]
"""

import argparse
import collections
import json
import os
import random
import re
import shutil
import subprocess
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.join(REPO, 'build', 'Debug', 'bin')
LIB = os.path.join(REPO, 'build', 'Debug', 'lib')
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'lambda-oracle')
TESTDIR = os.path.join(REPO, 'tests', 'lean-verify-lambda')
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'lambda')
MTLRUN = os.path.join(SCRATCH, 'bin', 'mtlrun')
FUNCTIONAL_SRC = os.path.join(REPO, 'source', 'standard-modules', 'functional', 'functional.slang')
ENV = dict(os.environ, DYLD_LIBRARY_PATH=LIB, LD_LIBRARY_PATH=LIB)
M32 = 0xFFFFFFFF


# ============================================================== expressions

class E:
    """An expression: Slang text (with @IN(k)@ placeholders), oracle s-expression, type."""

    def __init__(self, s, x, t):
        self.s, self.x, self.t = s, x, t


def lit(n):
    return E('(%d)' % n if n < 0 else str(n), '(lit %d)' % n, 'int')


def flit(n):
    return E('%d.0' % n if n >= 0 else '(%d.0)' % n, '(lit %d)' % n, 'float')


def var(name, t):
    return E(name, '(var %s)' % name, t)


def binop(op, a, b, t=None):
    t = t or a.t
    if op in ('min', 'max'):
        # rendered with ?: because slangi cannot compile min/max (E41011, see the report)
        return E('((%s) %s (%s) ? (%s) : (%s))' % (a.s, '<' if op == 'min' else '>', b.s, a.s, b.s),
                 '(bin %s %s %s)' % (op, a.x, b.x), t)
    if op in ('<', '<=', '==', '!='):
        t = 'bool'
    if op in ('&&', '||'):
        t = 'bool'
    return E('(%s %s %s)' % (a.s, op, b.s), '(bin %s %s %s)' % (op, a.x, b.x), t)


def cond(c, a, b):
    return E('(%s ? %s : %s)' % (c.s, a.s, b.s), '(cond %s %s %s)' % (c.x, a.x, b.x), a.t)


def to_int(e):
    if e.t == 'int':
        return e
    if e.t == 'bool':
        return E('int(%s)' % e.s, '(un b2i %s)' % e.x, 'int')
    if e.t == 'float':
        return E('int(%s)' % e.s, '(un id %s)' % e.x, 'int')
    raise ValueError(e.t)


def to_float(e):
    if e.t == 'float':
        return e
    return E('float(%s)' % to_int(e).s, '(un id %s)' % to_int(e).x, 'float')


def call(f, args, t):
    return E('%s(%s)' % (f.s, ', '.join(a.s for a in args)),
             '(call %s %s)' % (f.x, ' '.join(a.x for a in args)), t)


def idx(a, i, t):
    if isinstance(i, int):
        return E('%s[%d]' % (a.s, i), '(idx %s (lit %d))' % (a.x, i), t)
    return E('%s[%s]' % (a.s, i.s), '(idx %s %s)' % (a.x, i.x), t)


def field(a, k):
    return E('%s.%s' % (a.s, 'ab'[k]), '(idx %s (lit %d))' % (a.x, k), 'int')


class S:
    """A statement: Slang lines and the oracle s-expression."""

    def __init__(self, lines, x):
        self.lines, self.x = (lines if isinstance(lines, list) else [lines]), x


def decl(name, e, ty_text=None, kw=None):
    if kw:
        return S('%s %s = %s;' % (kw, name, e.s), '(decl %s %s)' % (name, e.x))
    return S('%s %s = %s;' % (ty_text or tyname(e.t), name, e.s), '(decl %s %s)' % (name, e.x))


def assign(name, e):
    return S('%s = %s;' % (name, e.s), '(set %s %s)' % (name, e.x))


def ret(e):
    return S('return %s;' % e.s, '(ret %s)' % e.x)


def ite(c, a, b):
    lines = ['if (%s) {' % c.s] + [l for s in a for l in s.lines] + ['} else {'] + \
        [l for s in b for l in s.lines] + ['}']
    return S(lines, '(if %s (%s) (%s))' % (c.x, ' '.join(s.x for s in a), ' '.join(s.x for s in b)))


def loop(v, lo, hi, body):
    lines = ['for (int %s = %d; %s < %d; %s++) {' % (v, lo, v, hi, v)] + \
        [l for s in body for l in s.lines] + ['}']
    return S(lines, '(for %s %d %d (%s))' % (v, lo, hi, ' '.join(s.x for s in body)))


def switch(e, cases, dflt):
    lines = ['switch (%s) {' % e.s]
    xs = []
    for k, body in cases:
        lines += ['case %d: {' % k] + [l for s in body for l in s.lines] + ['break; }']
        xs.append('(%d (%s))' % (k, ' '.join(s.x for s in body)))
    lines += ['default: {'] + [l for s in dflt for l in s.lines] + ['break; }', '}']
    return S(lines, '(sw %s (%s) (%s))' % (e.x, ' '.join(xs), ' '.join(s.x for s in dflt)))


def out(e):
    e = to_int(e)
    return S('@OUT(%s)@' % e.s, '(out %s)' % e.x)


def tyname(t):
    if isinstance(t, tuple):
        if t[0] == 'arr':
            return 'Array<%s, %d>' % (tyname(t[1]), t[2])
        if t[0] == 'vec':
            return 'vector<%s, %d>' % (t[1], t[2])
        if t[0] == 'mat':
            return '%s matrix<%s, %d, %d>' % (t[4], t[1], t[2], t[3])
    return t


def lam_params(ps):
    return ', '.join('%s %s' % (tyname(t), n) for n, t in ps)


def lam(ps, body, rt):
    """A lambda; `body` is an E (expression body) or a list of S (block body)."""
    names = ' '.join(n for n, _ in ps)
    if isinstance(body, E):
        return E('((%s) => %s)' % (lam_params(ps), body.s),
                 '(lam (%s) ((ret %s)))' % (names, body.x), ('fn', rt))
    lines = ' '.join(l for s in body for l in s.lines)
    return E('((%s) => { %s })' % (lam_params(ps), lines),
             '(lam (%s) (%s))' % (names, ' '.join(s.x for s in body)), ('fn', rt))


def flatten_out(e, t):
    """Output statements for every leaf of a value `e` of type `t` (e must be a variable)."""
    if t in ('int', 'float', 'bool'):
        return [out(E(e.s, e.x, t))]
    if t == 'S':
        return [out(field(e, 0)), out(field(e, 1))]
    if t[0] in ('arr', 'vec'):
        res = []
        for i in range(t[2]):
            res += flatten_out(idx(e, i, t[1]), t[1])
        if t[0] == 'arr':
            res.append(out(E('%s.getCount()' % e.s, '(len %s)' % e.x, 'int')))
        return res
    if t[0] == 'mat':
        res = []
        for r in range(t[2]):
            for c in range(t[3]):
                res.append(out(E('%s[%d][%d]' % (e.s, r, c), '(idx (idx %s (lit %d)) (lit %d))' % (e.x, r, c),
                                 t[1])))
        return res
    raise ValueError(t)


# ============================================================== generator

class Ctx:
    def __init__(self, rng, inputs):
        self.rng = rng
        self.inputs = inputs
        self.decls = []      # top-level Slang text
        self.fns = []        # oracle named functions
        self.globs = []      # (name, sexpr init)
        self.blocks = []     # list of (feature, [S])
        self.n = 0
        self.needs = set()

    def fresh(self, p):
        self.n += 1
        return '%s%d' % (p, self.n)

    def inp(self, k=None):
        k = self.rng.randrange(len(self.inputs)) if k is None else k
        return E('@IN(%d)@' % k, '(lit %d)' % self.inputs[k], 'int')

    def small(self):
        return self.rng.randint(-5, 5)


def iexpr(ctx, atoms, depth=2):
    """A random int expression over int atoms; bounded magnitude."""
    rng = ctx.rng
    if depth == 0 or rng.random() < 0.3:
        if atoms and rng.random() < 0.75:
            return rng.choice(atoms)
        return rng.choice([lit(ctx.small()), ctx.inp(), ctx.inp()])
    k = rng.randrange(6)
    a = iexpr(ctx, atoms, depth - 1)
    if k == 0:
        return binop('+', a, iexpr(ctx, atoms, depth - 1))
    if k == 1:
        return binop('-', a, iexpr(ctx, atoms, depth - 1))
    if k == 2:
        return binop('*', a, lit(rng.randint(-3, 3)))
    if k == 3:
        return binop(rng.choice(['min', 'max']), a, iexpr(ctx, atoms, depth - 1))
    if k == 4:
        b = iexpr(ctx, atoms, depth - 1)
        return cond(binop(rng.choice(['<', '<=', '==', '!=']), a, b), b, a)
    return binop('+', a, lit(ctx.small()))


def block_body(ctx, atoms, kind):
    """A block body returning int: early return, loop, switch."""
    rng = ctx.rng
    t = ctx.fresh('t')
    body = [decl(t, iexpr(ctx, atoms, 1), 'int')]
    tv = var(t, 'int')
    if kind == 'early':
        c = binop(rng.choice(['<', '<=', '!=']), iexpr(ctx, atoms, 1), lit(ctx.small()))
        body.append(ite(c, [ret(binop('+', tv, lit(ctx.small())))], []))
        body.append(ret(binop('-', tv, iexpr(ctx, atoms, 1))))
    elif kind == 'loop':
        i = ctx.fresh('i')
        n = rng.randint(0, 4)
        inner = [assign(t, binop('+', tv, binop('*', var(i, 'int'), lit(rng.randint(-2, 2)))))]
        if rng.random() < 0.5:
            inner.append(ite(binop('<', lit(rng.randint(5, 40)), tv), [ret(tv)], []))
        body.append(loop(i, 0, n, inner))
        body.append(ret(tv))
    else:  # switch
        ctx.needs.add('switch')
        sel = iexpr(ctx, atoms, 1)
        cases = []
        for k in rng.sample(range(-2, 4), rng.randint(1, 3)):
            cases.append((k, [assign(t, binop('+', tv, lit(ctx.small())))]))
        body.append(switch(sel, cases, [assign(t, binop('-', tv, lit(1)))]))
        body.append(ret(tv))
    return body


def f_arity(ctx):
    """Lambdas with 0-4 parameters of int/float/bool, expression or block body, called 1-3 times,
    capturing an int local."""
    rng = ctx.rng
    c = ctx.fresh('c')
    st = [decl(c, iexpr(ctx, [], 1), 'int')]
    n = rng.randint(0, 4)
    ps = [(ctx.fresh('p'), rng.choice(['int', 'int', 'float', 'bool'])) for _ in range(n)]
    atoms = [var(c, 'int')]
    for p, t in ps:
        v = var(p, t)
        if t == 'int':
            atoms.append(v)
        elif t == 'float':
            atoms.append(to_int(v))
        else:
            atoms.append(cond(v, lit(rng.randint(1, 4)), lit(rng.randint(-4, 0))))
    kind = rng.choice(['expr', 'expr', 'early', 'loop', 'switch'])
    if kind == 'expr':
        body = iexpr(ctx, atoms, 2)
        if rng.random() < 0.3:   # float-typed result
            body = to_float(body)
    else:
        body = block_body(ctx, atoms, kind)
    f = ctx.fresh('f')
    le = lam(ps, body, 'int')
    st.append(decl(f, le, kw='let'))
    if rng.random() < 0.5:   # by-value: change the capture after creating the lambda
        st.append(assign(c, binop('+', var(c, 'int'), lit(rng.randint(1, 9)))))
    for _ in range(rng.randint(1, 3)):
        args = []
        for _, t in ps:
            a = iexpr(ctx, [var(c, 'int')], 1)
            args.append(a if t == 'int' else (to_float(a) if t == 'float' else binop('<', a, lit(0))))
        st.append(out(call(var(f, None), args, 'int' if not (isinstance(body, E) and body.t == 'float') else 'float')))
    return st


def f_capture(ctx):
    """Captures of scalars, vectors, structs, arrays, another lambda; assignment afterwards."""
    rng = ctx.rng
    kind = rng.choice(['vec', 'struct', 'arr', 'lam', 'float'])
    st = []
    x = ctx.fresh('x')
    xv = var(x, 'int')
    if kind == 'vec':
        v = ctx.fresh('v')
        es = [iexpr(ctx, [], 1) for _ in range(3)]
        st.append(S('int3 %s = int3(%s);' % (v, ', '.join(e.s for e in es)),
                    '(decl %s (mk %s))' % (v, ' '.join(e.x for e in es))))
        k = rng.randrange(3)
        body = binop('+', xv, idx(var(v, 'int3'), k, 'int'))
        after = S('%s[%d] = %s;' % (v, k, lit(ctx.small()).s), '(setidx %s (lit %d) %s)' % (v, k, lit(ctx.small()).x))
        after = S('%s[%d] = %s;' % (v, k, '7'), '(setidx %s (lit %d) (lit 7))' % (v, k))
    elif kind == 'struct':
        v = ctx.fresh('s')
        a, b = iexpr(ctx, [], 1), iexpr(ctx, [], 1)
        st.append(S('S %s = S(%s, %s);' % (v, a.s, b.s), '(decl %s (mk %s %s))' % (v, a.x, b.x)))
        k = rng.randrange(2)
        body = binop('-', field(var(v, 'S'), k), xv)
        after = S('%s.%s = 9;' % (v, 'ab'[k]), '(setidx %s (lit %d) (lit 9))' % (v, k))
    elif kind == 'arr':
        v = ctx.fresh('a')
        n = rng.randint(1, 4)
        es = [iexpr(ctx, [], 1) for _ in range(n)]
        st.append(S('int %s[%d] = { %s };' % (v, n, ', '.join(e.s for e in es)),
                    '(decl %s (mk %s))' % (v, ' '.join(e.x for e in es))))
        k = rng.randrange(n)
        body = binop('+', idx(var(v, None), binop('min', binop('max', xv, lit(0)), lit(n - 1)), 'int'), lit(k))
        after = S('%s[%d] = 11;' % (v, k), '(setidx %s (lit %d) (lit 11))' % (v, k))
    elif kind == 'float':
        v = ctx.fresh('fl')
        e = to_float(iexpr(ctx, [], 1))
        st.append(S('float %s = %s;' % (v, e.s), '(decl %s %s)' % (v, e.x)))
        body = binop('+', to_int(binop('*', var(v, 'float'), flit(2))), xv)
        after = S('%s = 5.0;' % v, '(set %s (lit 5))' % v)
    else:
        c = ctx.fresh('c')
        st.append(decl(c, iexpr(ctx, [], 1), 'int'))
        g = ctx.fresh('g')
        st.append(decl(g, lam([(ctx.fresh('y'), 'int')], binop('*', var(c, 'int'), lit(2)), 'int'), kw='let'))
        body = binop('+', call(var(g, None), [xv], 'int'), var(c, 'int'))
        after = S('%s = 100;' % c, '(set %s (lit 100))' % c)
    f = ctx.fresh('f')
    st.append(decl(f, lam([(x, 'int')], body, 'int'), kw='let'))
    if rng.random() < 0.7:
        st.append(after)
    for _ in range(rng.randint(1, 2)):
        st.append(out(call(var(f, None), [iexpr(ctx, [], 1)], 'int')))
    return st


def f_loopvar(ctx):
    """One closure per loop iteration: called inside the iteration, and stored in an
    `IFunc<int,int>` array and called after the loop."""
    rng = ctx.rng
    n = rng.randint(1, 4)
    i = ctx.fresh('i')
    acc = ctx.fresh('acc')
    arr = ctx.fresh('fa')
    y = ctx.fresh('y')
    store = rng.random() < 0.5
    st = [decl(acc, lit(0), 'int')]
    if store:
        st.append(S('IFunc<int, int> %s[%d];' % (arr, n), '(decl %s (mk %s))' % (arr, ' '.join(['(lit 0)'] * n))))
    body_e = binop('+', binop('*', var(y, 'int'), var(i, 'int')), iexpr(ctx, [var(i, 'int')], 1))
    f = ctx.fresh('f')
    inner = [decl(f, lam([(y, 'int')], body_e, 'int'), kw='let'),
             assign(acc, binop('+', var(acc, 'int'), call(var(f, None), [ctx.inp()], 'int')))]
    if store:
        inner.append(S('%s[%s] = %s;' % (arr, i, f), '(setidx %s (var %s) (var %s))' % (arr, i, f)))
    st.append(loop(i, 0, n, inner))
    st.append(out(var(acc, 'int')))
    if store:
        for k in range(n):
            st.append(out(call(idx(var(arr, None), k, None), [lit(k + 1)], 'int')))
    return st


def f_this(ctx):
    """A method creates a lambda that captures `this` members."""
    rng = ctx.rng
    sname = ctx.fresh('H')
    ctx.decls.append('struct %s { int m; int k; int run(int x) { let f = (int y) => y * k + m + this.m; '
                     'return f(x) + f(1); } }' % sname)
    m, k = iexpr(ctx, [], 1), lit(rng.randint(-3, 3))
    h = ctx.fresh('h')
    x = iexpr(ctx, [], 1)
    # oracle: run(x) = (x*k + m + m) + (1*k + m + m)
    mv = var(h + '_m', 'int')
    kv = var(h + '_k', 'int')
    st = [S('%s %s = { %s, %s };' % (sname, h, m.s, k.s), '(decl %s_m %s) (decl %s_k %s)' % (h, m.x, h, k.x))]
    one = lambda xx: binop('+', binop('+', binop('*', xx, kv), mv), mv)
    st.append(S('@OUT(%s.run(%s))@' % (h, x.s),
                '(out %s)' % binop('+', one(x), one(lit(1))).x))
    return st


def f_generic(ctx):
    """Captures of a generic value parameter and of a generic-typed value; lambdas passed
    through 1-3 levels of generic functions."""
    rng = ctx.rng
    kind = rng.choice(['K', 'T', 'levels', 'levels', 'ret'])
    st = []
    if kind == 'K':
        g = ctx.fresh('gk')
        K = rng.randint(-4, 4)
        ctx.decls.append('int %s<let K : int>(int x) { let f = (int y) => y * K + x; return f(x + 1); }' % g)
        x = iexpr(ctx, [], 1)
        st.append(S('@OUT(%s<%d>(%s))@' % (g, K, x.s),
                    '(out %s)' % binop('+', binop('*', binop('+', x, lit(1)), lit(K)), x).x))
    elif kind == 'T':
        g = ctx.fresh('gt')
        ctx.decls.append('int %s<T : IInteger>(T t, int x) { let f = (int y) => y - t.toInt(); return f(x) + f(2 * x); }' % g)
        a, x = iexpr(ctx, [], 1), iexpr(ctx, [], 1)
        ty = rng.choice(['int', 'uint', 'int16_t'])
        if ty != 'int':
            a = binop('+', binop('*', a, lit(0)), lit(rng.randint(0, 9)))
        st.append(S('@OUT(%s(%s(%s), %s))@' % (g, ty, a.s, x.s),
                    '(out %s)' % binop('+', binop('-', x, a), binop('-', binop('*', x, lit(2)), a)).x))
    elif kind == 'ret':
        g = ctx.fresh('gr')
        ctx.decls.append('R %s<R, F : IFunc<R, int>>(F f, int x) { return f(x); }' % g)
        c = ctx.fresh('c')
        st.append(decl(c, iexpr(ctx, [], 1), 'int'))
        y = ctx.fresh('y')
        body = binop('<', var(y, 'int'), var(c, 'int'))
        st.append(out(E('%s(((int %s) => %s), %s)' % (g, y, body.s, '@IN(0)@'),
                        '(call (lam (%s) ((ret %s))) %s)' % (y, body.x, ctx.inp(0).x), 'bool')))
    else:
        levels = rng.randint(1, 3)
        base = ctx.fresh('ap')
        ctx.decls.append('int %s1<F : IFunc<int, int>>(F f, int x) { return f(x) + 1; }' % base)
        for L in range(2, levels + 1):
            ctx.decls.append('int %s%d<F : IFunc<int, int>>(F f, int x) { return %s%d(f, x * 2); }' % (base, L, base, L - 1))
        c = ctx.fresh('c')
        st.append(decl(c, iexpr(ctx, [], 1), 'int'))
        y = ctx.fresh('y')
        body = iexpr(ctx, [var(y, 'int'), var(c, 'int')], 2)
        f = ctx.fresh('f')
        functor = rng.random() < 0.3
        if functor:
            sname = ctx.fresh('Fn')
            ctx.decls.append('struct %s : IFunc<int, int> { int %s; int operator()(int %s) { return %s; } }' % (sname, c, y, body.s))
            # oracle: a function object whose field c holds the value
            st.append(S('%s %s = { %s };' % (sname, f, c),
                        '(decl %s (functor ((%s (var %s))) (%s) ((ret %s))))' % (f, c, c, y, body.x)))
        else:
            st.append(decl(f, lam([(y, 'int')], body, 'int'), kw='let'))
        x = iexpr(ctx, [], 1)
        xx = x
        for _ in range(levels - 1):
            xx = binop('*', xx, lit(2))
        st.append(S('@OUT(%s%d(%s, %s))@' % (base, levels, f, x.s),
                    '(out %s)' % binop('+', call(var(f, None), [xx], 'int'), lit(1)).x))
    return st


def f_logic(ctx):
    """Lambda calls as operands of &&, ||, ?: ; a side-effecting lambda on the right of && / ||
    (writes a global, so short-circuit is visible)."""
    rng = ctx.rng
    c = ctx.fresh('c')
    st = [decl(c, iexpr(ctx, [], 1), 'int')]
    p, q = ctx.fresh('p'), ctx.fresh('q')
    y = ctx.fresh('y')
    st.append(decl(p, lam([(y, 'int')], binop(rng.choice(['<', '<=', '!=']), var(y, 'int'), var(c, 'int')), 'bool'), kw='let'))
    st.append(decl(q, lam([(y, 'int')], iexpr(ctx, [var(y, 'int'), var(c, 'int')], 2), 'int'), kw='let'))
    a1, a2 = iexpr(ctx, [], 1), iexpr(ctx, [], 1)
    pc = lambda a: call(var(p, None), [a], 'bool')
    qc = lambda a: call(var(q, None), [a], 'int')
    st.append(out(cond(binop(rng.choice(['&&', '||']), pc(a1), pc(a2)), qc(a1), qc(a2))))
    if rng.random() < 0.5:
        g = ctx.fresh('gc')
        ctx.needs.add('static')
        ctx.decls.append('static int %s = 0;' % g)
        ctx.globs.append((g, '(lit 0)'))
        z = ctx.fresh('z')
        bump = lam([(z, 'int')], [S('%s = %s + %s;' % (g, g, z), '(gset %s (bin + (glob %s) (var %s)))' % (g, g, z)),
                                  S('return %s > 0;' % g, '(ret (bin < (lit 0) (glob %s)))' % g)], 'bool')
        b = ctx.fresh('b')
        st.append(decl(b, bump, kw='let'))
        op = rng.choice(['&&', '||'])
        st.append(out(binop(op, pc(a1), call(var(b, None), [lit(rng.randint(1, 5))], 'bool'))))
        st.append(out(E(g, '(glob %s)' % g, 'int')))
    return st


def f_functype(ctx):
    """`functype` parameters with non-capturing lambdas and named functions; return conversion
    int -> float."""
    rng = ctx.rng
    ap = ctx.fresh('aft')
    ctx.decls.append('int %s(functype(int, int) -> int f, int a, int b) { return f(a, b) + f(b, a); }' % ap)
    st = []
    a, b = iexpr(ctx, [], 1), iexpr(ctx, [], 1)
    x, y = ctx.fresh('x'), ctx.fresh('y')
    body = iexpr(ctx, [var(x, 'int'), var(y, 'int')], 2)
    if rng.random() < 0.5:
        nf = ctx.fresh('nf')
        ctx.decls.append('int %s(int %s, int %s) { return %s; }' % (nf, x, y, body.s))
        ctx.fns.append('(%s (%s %s) (ret %s))' % (nf, x, y, body.x))
        fe = E(nf, '(fnref %s)' % nf, None)
    else:
        fe = E('((int %s, int %s) => %s)' % (x, y, body.s), '(lam (%s %s) ((ret %s)))' % (x, y, body.x), None)
    two = lambda u, v: call(fe, [u, v], 'int')
    st.append(S('@OUT(%s(%s, %s, %s))@' % (ap, fe.s, a.s, b.s), '(out %s)' % binop('+', two(a, b), two(b, a)).x))
    # implicit return conversion: lambda returning int where functype returns float
    fc = ctx.fresh('afc')
    ctx.decls.append('float %s(functype(int) -> float f, int a) { return f(a) * 2.0; }' % fc)
    z = ctx.fresh('z')
    zb = iexpr(ctx, [var(z, 'int')], 1)
    a = iexpr(ctx, [], 1)
    st.append(S('@OUT(int(%s(((int %s) => %s), %s)))@' % (fc, z, zb.s, a.s),
                '(out (bin * (call (lam (%s) ((ret %s))) %s) (lit 2)))' % (z, zb.x, a.x)))
    return st


def f_mutating(ctx):
    """An `IMutatingFunc` function object called through a generic `inout` parameter."""
    rng = ctx.rng
    sname = ctx.fresh('Cnt')
    k = rng.randint(1, 3)
    ctx.decls.append('struct %s : IMutatingFunc<int, int> { int n; [mutating] int operator()(int x) '
                     '{ n = n + %d; return x * 2 + n; } }' % (sname, k))
    cm = ctx.fresh('callm')
    ctx.decls.append('int %s<F : IMutatingFunc<int, int>>(inout F f, int x) { return f(x); }' % cm)
    c = ctx.fresh('m')
    init = iexpr(ctx, [], 1)
    body = '((set n (bin + (var n) (lit %d))) (ret (bin + (bin * (var x) (lit 2)) (var n))))' % k
    st = [S('%s %s = { %s };' % (sname, c, init.s), '(decl %s (functor ((n %s)) (x) %s))' % (c, init.x, body))]
    for _ in range(rng.randint(1, 3)):
        a = iexpr(ctx, [], 1)
        st.append(S('@OUT(%s(%s, %s))@' % (cm, c, a.s), '(out (callm %s %s))' % (c, a.x)))
    return st


def f_helper(ctx):
    """A lambda made in a helper and returned as `IFunc<int,int>`, stored in a struct field of
    interface type, or in a generic box."""
    rng = ctx.rng
    kind = rng.choice(['ret', 'field', 'box'])
    c = ctx.fresh('c')
    st = [decl(c, iexpr(ctx, [], 1), 'int')]
    y = ctx.fresh('y')
    body = iexpr(ctx, [var(y, 'int'), var(c, 'int')], 2)
    if kind == 'ret':
        mk = ctx.fresh('mk')
        ctx.decls.append('IFunc<int, int> %s(int %s) { return (int %s) => %s; }' % (mk, c, y, body.s))
        h = ctx.fresh('k')
        st.append(S('let %s = %s(%s);' % (h, mk, c), '(decl %s (lam (%s) ((ret %s))))' % (h, y, body.x)))
    elif kind == 'field':
        bx = ctx.fresh('Box')
        ctx.decls.append('struct %s { IFunc<int, int> f; int run(int x) { return f(x); } }' % bx)
        h = ctx.fresh('k')
        st.append(S('%s %s_b; %s_b.f = (int %s) => %s; let %s = %s_b.f;' % (bx, h, h, y, body.s, h, h),
                    '(decl %s (lam (%s) ((ret %s))))' % (h, y, body.x)))
    else:
        bx = ctx.fresh('GBox')
        ctx.decls.append('struct %s<F : IFunc<int, int>> { F f; int run(int x) { return f(x); } }\n'
                         '%s<F> mk%s<F : IFunc<int, int>>(F f) { %s<F> b; b.f = f; return b; }' % (bx, bx, bx, bx))
        h = ctx.fresh('k')
        st.append(S('let %s_b = mk%s((int %s) => %s);' % (h, bx, y, body.s),
                    '(decl %s (lam (%s) ((ret %s))))' % (h, y, body.x)))
        st.append(assign(c, lit(99)))
        for _ in range(rng.randint(1, 2)):
            a = iexpr(ctx, [], 1)
            st.append(S('@OUT(%s_b.run(%s))@' % (h, a.s), '(out (call (var %s) %s))' % (h, a.x)))
        return st
    st.append(assign(c, lit(99)))
    for _ in range(rng.randint(1, 2)):
        st.append(out(call(var(h, None), [iexpr(ctx, [], 1)], 'int')))
    return st


ELEM = ['int', 'float', 'bool', 'S', 'arr']


def elem_type(rng):
    t = rng.choice(ELEM)
    return ('arr', 'int', rng.randint(1, 2)) if t == 'arr' else t


def make_value(ctx, t, atoms):
    """An expression of type t built from int atoms (for lambda bodies; may need a block)."""
    rng = ctx.rng
    if t == 'int':
        return iexpr(ctx, atoms, 1), []
    if t == 'float':
        return binop('+', to_float(iexpr(ctx, atoms, 1)), flit(rng.randint(-2, 2))), []
    if t == 'bool':
        return binop(rng.choice(['<', '<=', '!=']), iexpr(ctx, atoms, 1), lit(ctx.small())), []
    if t == 'S':
        a, b = iexpr(ctx, atoms, 1), iexpr(ctx, atoms, 1)
        return E('S(%s, %s)' % (a.s, b.s), '(mk %s %s)' % (a.x, b.x), 'S'), []
    if t[0] == 'arr':
        tmp = ctx.fresh('tm')
        es = [iexpr(ctx, atoms, 1) for _ in range(t[2])]
        pre = [S('%s %s = { %s };' % (tyname(t), tmp, ', '.join(e.s for e in es)),
                 '(decl %s (mk %s))' % (tmp, ' '.join(e.x for e in es)))]
        return var(tmp, t), pre
    raise ValueError(t)


def elem_atom(e, t):
    """An int view of a value of element type t."""
    if t == 'int':
        return e
    if t == 'float':
        return to_int(e)
    if t == 'bool':
        return cond(e, lit(3), lit(-2))
    if t == 'S':
        return binop('-', field(e, 0), field(e, 1))
    if t[0] == 'arr':
        return idx(e, t[2] - 1, 'int')
    raise ValueError(t)


def fun_to(ctx, tin, tout, extra_atoms, allow_named=True, gen=False):
    """A function value from tin to tout: lambda (expr/block), named function, or function object."""
    rng = ctx.rng
    x = ctx.fresh('e')
    a = elem_atom(var(x, tin), tin)
    v, pre = make_value(ctx, tout, [a] + extra_atoms)
    form = rng.choice(['lam', 'lam', 'named', 'functor']) if allow_named else 'lam'
    if gen and form == 'named':
        form = 'lam'
    if form == 'named' and not extra_atoms:
        nf = ctx.fresh('nf')
        lines = ' '.join(l for s in pre for l in s.lines)
        ctx.decls.append('%s %s(%s %s) { %s return %s; }' % (tyname(tout), nf, tyname(tin), x, lines, v.s))
        ctx.fns.append('(%s (%s) %s (ret %s))' % (nf, x, ' '.join(s.x for s in pre), v.x))
        return E(nf, '(fnref %s)' % nf, None)
    if form == 'functor':
        sname = ctx.fresh('Fo')
        flds = [(e.s, e.x) for e in extra_atoms if re.fullmatch(r'[a-z]+\d+', e.s)]
        # function object with the captured locals as fields of the same names
        lines = ' '.join(l for s in pre for l in s.lines)
        fdecl = ' '.join('int %s;' % n for n, _ in flds)
        ctx.decls.append('struct %s : IFunc<%s, %s> { %s %s operator()(%s %s) { %s return %s; } }' % (
            sname, tyname(tout), tyname(tin), fdecl, tyname(tout), tyname(tin), x, lines, v.s))
        inst = E('%s(%s)' % (sname, ', '.join(n for n, _ in flds)) if flds else '%s()' % sname,
                 '(functor (%s) (%s) (%s))' % (' '.join('(%s %s)' % (n, xx) for n, xx in flds), x,
                                              ' '.join([s.x for s in pre] + ['(ret %s)' % v.x])), None)
        if not flds:
            ctx.decls[-1] = ctx.decls[-1]
        return inst
    if pre:
        return lam([(x, tin)], pre + [ret(v)], tout)
    return lam([(x, tin)], v, tout)


def f_arr(ctx):
    """slang.functional on Array: map (type change, map of map), generate, constructor."""
    rng = ctx.rng
    ctx.needs.add('functional')
    ctx.needs.add('functional-array')
    n = rng.choice([0, 1, 1, 2, 3, 5])
    c = ctx.fresh('c')
    st = [decl(c, iexpr(ctx, [], 1), 'int')]
    cv = var(c, 'int')
    a = ctx.fresh('A')
    t0 = 'int' if rng.random() < 0.6 else elem_type(rng)
    how = rng.choice(['lit', 'gen', 'ctor'])
    if how == 'lit' and t0 == 'int':
        es = [iexpr(ctx, [cv], 1) for _ in range(n)]
        st.append(S('Array<int, %d> %s = { %s };' % (n, a, ', '.join(e.s for e in es)),
                    '(decl %s (mk %s))' % (a, ' '.join(e.x for e in es))))
    else:
        i = ctx.fresh('i')
        # generate / constructors take IFunc only (no functype overload): no named function
        f = fun_to(ctx, 'int', t0, [cv] if rng.random() < 0.7 else [], gen=True)
        if how == 'ctor':
            st.append(S('%s %s = %s(%s);' % (tyname(('arr', t0, n)), a, tyname(('arr', t0, n)), f.s),
                        '(decl %s (gen %d %s))' % (a, n, f.x)))
        else:
            st.append(S('let %s = %s.generate(%s);' % (a, tyname(('arr', t0, n)), f.s),
                        '(decl %s (gen %d %s))' % (a, n, f.x)))
    t = t0
    cur = a
    for _ in range(rng.randint(1, 3)):
        t2 = elem_type(rng) if rng.random() < 0.5 else 'int'
        f = fun_to(ctx, t, t2, [cv] if rng.random() < 0.6 else [])
        nxt = ctx.fresh('B')
        st.append(S('let %s = %s.map(%s);' % (nxt, cur, f.s), '(decl %s (map %s (var %s)))' % (nxt, f.x, cur)))
        if rng.random() < 0.4:
            st.append(assign(c, binop('+', cv, lit(1))))
        cur, t = nxt, t2
    st += flatten_out(var(cur, ('arr', t, n)), ('arr', t, n))
    return st


def f_vec(ctx):
    """slang.functional on vector: map, generate, constructor."""
    rng = ctx.rng
    ctx.needs.add('functional')
    n = rng.randint(1, 4)
    base = rng.choice(['int', 'float', 'bool'])
    c = ctx.fresh('c')
    st = [decl(c, iexpr(ctx, [], 1), 'int')]
    cv = var(c, 'int')
    v = ctx.fresh('V')
    f = fun_to(ctx, 'int', base, [cv] if rng.random() < 0.7 else [], gen=True)
    vt = ('vec', base, n)
    if rng.random() < 0.5:
        st.append(S('%s %s = %s(%s);' % (tyname(vt), v, tyname(vt), f.s), '(decl %s (gen %d %s))' % (v, n, f.x)))
    else:
        st.append(S('let %s = %s.generate(%s);' % (v, tyname(vt), f.s), '(decl %s (gen %d %s))' % (v, n, f.x)))
    cur, t = v, base
    for _ in range(rng.randint(1, 2)):
        t2 = rng.choice(['int', 'float', 'bool'])
        f = fun_to(ctx, t, t2, [cv] if rng.random() < 0.6 else [])
        nxt = ctx.fresh('W')
        st.append(S('let %s = %s.map(%s);' % (nxt, cur, f.s), '(decl %s (map %s (var %s)))' % (nxt, f.x, cur)))
        cur, t = nxt, t2
    st += flatten_out(var(cur, ('vec', t, n)), ('vec', t, n))
    return st


def f_mat(ctx):
    """slang.functional on matrix (row_major / column_major): generate, constructor, map."""
    rng = ctx.rng
    ctx.needs.add('functional')
    r, cc = rng.randint(2, 4), rng.randint(2, 4)
    base = rng.choice(['int', 'int', 'float'])
    lay = rng.choice(['row_major', 'column_major'])
    c = ctx.fresh('c')
    st = [decl(c, iexpr(ctx, [], 1), 'int')]
    cv = var(c, 'int')
    m = ctx.fresh('Mx')
    i, j = ctx.fresh('r'), ctx.fresh('k')
    atoms = [binop('*', var(i, 'int'), lit(10)), var(j, 'int'), cv]
    body = binop('+', binop('+', binop('*', var(i, 'int'), lit(rng.choice([4, 10]))), var(j, 'int')), iexpr(ctx, [cv], 1))
    if base == 'float':
        body = to_float(body)
    lam_e = E('((int %s, int %s) => %s)' % (i, j, body.s), '(lam (%s %s) ((ret %s)))' % (i, j, body.x), None)
    mt = ('mat', base, r, cc, lay)
    if rng.random() < 0.5:
        st.append(S('%s %s = matrix<%s, %d, %d>(%s);' % (tyname(mt), m, base, r, cc, lam_e.s),
                    '(decl %s (gen2 %d %d %s))' % (m, r, cc, lam_e.x)))
    else:
        st.append(S('%s %s = matrix<%s, %d, %d>.generate(%s);' % (tyname(mt), m, base, r, cc, lam_e.s),
                    '(decl %s (gen2 %d %d %s))' % (m, r, cc, lam_e.x)))
    cur, t = m, base
    if rng.random() < 0.7:
        t2 = rng.choice(['int', 'float'])
        f = fun_to(ctx, t, t2, [cv] if rng.random() < 0.6 else [])
        nxt = ctx.fresh('Mm')
        st.append(S('let %s = %s.map(%s);' % (nxt, cur, f.s), '(decl %s (map2 %s (var %s)))' % (nxt, f.x, cur)))
        cur, t = nxt, t2
    st += flatten_out(var(cur, ('mat', t, r, cc, lay)), ('mat', t, r, cc, lay))
    return st


def f_sidefx(ctx):
    """A function object that writes a global, used by map / generate (call order and count are
    visible), and a lambda whose body changes a local through a named `inout` function."""
    rng = ctx.rng
    ctx.needs.add('static')
    kind = rng.choice(['arr', 'vec', 'mat', 'inout'])
    st = []
    if kind == 'inout':
        bump = ctx.fresh('bump')
        k = rng.randint(1, 3)
        ctx.decls.append('void %s(inout int t) { t = t * 2 + %d; }' % (bump, k))
        x, t = ctx.fresh('x'), ctx.fresh('t')
        f = ctx.fresh('f')
        st.append(S('let %s = (int %s) => { int %s = %s; %s(%s); %s(%s); return %s; };' % (f, x, t, x, bump, t, bump, t, t),
                    '(decl %s (lam (%s) ((decl %s (var %s)) (set %s (bin + (bin * (var %s) (lit 2)) (lit %d))) '
                    '(set %s (bin + (bin * (var %s) (lit 2)) (lit %d))) (ret (var %s)))))' % (f, x, t, x, t, t, k, t, t, k, t)))
        st.append(out(call(var(f, None), [iexpr(ctx, [], 1)], 'int')))
        ctx.needs.discard('static')
        return st
    ctx.needs.add('functional')
    g = ctx.fresh('gl')
    ctx.decls.append('static int %s = 0;' % g)
    ctx.globs.append((g, '(lit 0)'))
    sname = ctx.fresh('Lg')
    mulk = rng.choice([3, 5, 10])
    nin = 2 if kind == 'mat' else 1
    params = ['p%d' % q for q in range(nin)]
    ctx.decls.append('struct %s : IFunc<int, %s> { int operator()(%s) { %s = (%s * %d + %s) %% 1000; return %s; } }' % (
        sname, ', '.join(['int'] * nin), ', '.join('int ' + p for p in params), g, g, mulk,
        ' + '.join(params) + ' + 1', g))
    # oracle: % is not in the model; keep values small instead: no modulo needed if few calls
    ctx.decls[-1] = 'struct %s : IFunc<int, %s> { int operator()(%s) { %s = %s * %d + %s; return %s; } }' % (
        sname, ', '.join(['int'] * nin), ', '.join('int ' + p for p in params), g, g, mulk,
        ' + '.join(params) + ' + 1', g)
    plus = ' '.join(['(var %s)' % p for p in params])
    sumx = '(bin + (var p0) (lit 1))' if nin == 1 else '(bin + (bin + (var p0) (var p1)) (lit 1))'
    fobj = '(functor () (%s) ((gset %s (bin + (bin * (glob %s) (lit %d)) %s)) (ret (glob %s))))' % (
        ' '.join(params), g, g, mulk, sumx, g)
    o = ctx.fresh('O')
    if kind == 'arr':
        ctx.needs.add('functional-array')
        n = rng.randint(1, 4)
        if rng.random() < 0.5:
            st.append(S('let %s = Array<int, %d>.generate(%s());' % (o, n, sname), '(decl %s (gen %d %s))' % (o, n, fobj)))
        else:
            es = [lit(rng.randint(0, 3)) for _ in range(n)]
            st.append(S('Array<int, %d> %s_s = { %s }; let %s = %s_s.map(%s());' % (n, o, ', '.join(e.s for e in es), o, o, sname),
                        '(decl %s (map %s (mk %s)))' % (o, fobj, ' '.join(e.x for e in es))))
        st += flatten_out(var(o, ('arr', 'int', n)), ('arr', 'int', n))
    elif kind == 'vec':
        n = rng.randint(1, 4)
        st.append(S('let %s = vector<int, %d>.generate(%s());' % (o, n, sname), '(decl %s (gen %d %s))' % (o, n, fobj)))
        st += flatten_out(var(o, ('vec', 'int', n)), ('vec', 'int', n))
    else:
        r, cc = rng.randint(2, 3), rng.randint(2, 3)
        lay = rng.choice(['row_major', 'column_major'])
        mt = ('mat', 'int', r, cc, lay)
        st.append(S('%s %s = matrix<int, %d, %d>.generate(%s());' % (tyname(mt), o, r, cc, sname),
                    '(decl %s (gen2 %d %d %s))' % (o, r, cc, fobj)))
        st += flatten_out(var(o, mt), mt)
    st.append(out(E(g, '(glob %s)' % g, 'int')))
    return st


FEATURES = {
    'arity': f_arity, 'capture': f_capture, 'loopvar': f_loopvar, 'this': f_this,
    'generic': f_generic, 'logic': f_logic, 'functype': f_functype, 'mutating': f_mutating,
    'helper': f_helper, 'arr': f_arr, 'vec': f_vec, 'mat': f_mat, 'sidefx': f_sidefx,
}


def gen_program(rng, name, features=None):
    inputs = [rng.randint(-9, 9) for _ in range(4)]
    ctx = Ctx(rng, inputs)
    feats = features or [rng.choice(list(FEATURES)) for _ in range(rng.randint(1, 3))]
    for ft in feats:
        st = FEATURES[ft](ctx)
        ctx.blocks.append((ft, st))
    return ctx


def to_prog(ctx, keep=None):
    blocks = [b for k, b in enumerate(ctx.blocks) if keep is None or k in keep]
    body = [s for _, st in blocks for s in st]
    return {
        'inputs': ctx.inputs,
        'decls': ctx.decls,
        'needs': sorted(ctx.needs),
        'features': [ft for k, (ft, _) in enumerate(ctx.blocks) if keep is None or k in keep],
        'body': [l for s in body for l in s.lines],
        'spec': '(prog (fns %s) (globals %s) (body %s))' % (
            ' '.join(ctx.fns), ' '.join('(%s %s)' % g for g in ctx.globs), ' '.join(s.x for s in body)),
        'nblocks': len(ctx.blocks),
        'block_lines': [[l for s in st for l in s.lines] for _, st in ctx.blocks],
        'block_specs': [' '.join(s.x for s in st) for _, st in ctx.blocks],
        'fns': ctx.fns, 'globs': ctx.globs,
    }


# ============================================================== render

PRELUDE_PRINT = '[noinline] void emit(int v) { printf("%d\\n", v); }'
STRUCT_S = 'struct S { int a; int b; }'


def render(p, form):
    out_lines = []
    if 'functional' in p['needs']:
        out_lines.append('import slang.functional;')
    n = len(p['inputs'])
    if form in ('comp', 'compc'):
        for t in ('cpu', 'llvm', 'vk'):
            out_lines.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type%s' % (
                t, ' -Xslang -experimental-feature' if 'functional' in p['needs'] else ''))
        out_lines.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=inBuf' %
                         ' '.join(str(v & M32) for v in p['inputs']))
        out_lines.append('RWStructuredBuffer<int> inBuf;')
        out_lines.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outBuf' %
                         ' '.join(['0'] * max(p['nout'], 1)))
        out_lines.append('RWStructuredBuffer<int> outBuf;')
    else:
        out_lines.append(PRELUDE_PRINT)
        out_lines.append('[noinline] int inp(int k) { int a[%d] = { %s }; return a[k]; }' % (
            n, ', '.join(str(v) for v in p['inputs'])))
    out_lines.append(STRUCT_S)
    out_lines += [SUB_IN(dl, form, p) for dl in p['decls']]
    if form in ('comp', 'compc'):
        out_lines.append('[numthreads(1, 1, 1)]\nvoid computeMain()\n{')
    elif form == 'exe':
        out_lines.append('export __extern_cpp int main()\n{')
    else:
        out_lines.append('void main()\n{')
    k = [0]

    def sub(text):
        def rin(m):
            i = int(m.group(1))
            if form == 'compc':
                return '(%d)' % p['inputs'][i]
            if form == 'comp':
                return 'inBuf[%d]' % i
            return 'inp(%d)' % i
        text = re.sub(r'@IN\((\d+)\)@', rin, text)

        def rout(m):
            k[0] += 1
            if form in ('comp', 'compc'):
                return 'outBuf[%d] = %s;' % (k[0] - 1, m.group(1))
            return 'emit(%s);' % m.group(1)
        return re.sub(r'@OUT\((.*?)\)@(?=$|\s)', rout, text)
    for line in p['body']:
        out_lines.append('    ' + sub(line))
    if form == 'exe':
        out_lines.append('    return 0;')
    out_lines.append('}')
    return '\n'.join(out_lines) + '\n'


def SUB_IN(text, form, p):
    def rin(m):
        i = int(m.group(1))
        if form == 'compc':
            return '(%d)' % p['inputs'][i]
        if form == 'comp':
            return 'inBuf[%d]' % i
        return 'inp(%d)' % i
    return re.sub(r'@IN\((\d+)\)@', rin, text)


def checks(vals):
    return '\n'.join(['// CHECK: type: int32_t'] + ['// CHECK-NEXT: {{^}}%d{{$}}' % v for v in vals]) + '\n'


def oracle(specs):
    """specs: list of (name, spec) -> dict name -> list of ints or None."""
    text = '\n'.join('%s %s' % (n, s) for n, s in specs) + '\n'
    p = subprocess.run([ORACLE], input=text.encode(), capture_output=True, timeout=600)
    res = {}
    for line in p.stdout.decode().splitlines():
        parts = line.split()
        res[parts[0]] = None if parts[1:] == ['ILL'] else [int(x) for x in parts[1:]]
    return res


def setup_module_copies(d):
    os.makedirs(os.path.join(d, 'slang'), exist_ok=True)
    shutil.copy(FUNCTIONAL_SRC, os.path.join(d, 'slang', 'functional.slang'))
    sd = os.path.join(d, 'slangi')
    os.makedirs(os.path.join(sd, 'slang'), exist_ok=True)
    src = open(FUNCTIONAL_SRC).read()
    assert '[ExperimentalModule]\n' in src
    open(os.path.join(sd, 'slang', 'functional.slang'), 'w').write(src.replace('[ExperimentalModule]\n', ''))


def write_prog(d, name, p):
    for form in ('main', 'exe', 'comp', 'compc'):
        txt = render(p, form)
        if form in ('comp', 'compc'):
            txt += checks(p['expected'])
        path = os.path.join(d, 'slangi', name + '.main.slang') if form == 'main' else \
            os.path.join(d, '%s.%s.slang' % (name, form))
        open(path, 'w').write(txt)
    json.dump(p, open(os.path.join(d, name + '.json'), 'w'), indent=1)


def cmd_gen(a):
    os.makedirs(a.dir, exist_ok=True)
    setup_module_copies(a.dir)
    rng = random.Random(a.seed)
    progs = {}
    tries = 0
    while len(progs) < a.count and tries < a.count * 5:
        tries += 1
        name = 's%d_%04d' % (a.seed, len(progs))
        pool = a.features.split(',') if a.features else list(FEATURES)
        feats = ['mutating'] if 'mutating' in pool else []
        feats += [rng.choice(pool) for _ in range(rng.randint(1, 3) - len(feats) + 1)]
        ctx = gen_program(rng, name, feats)
        p = to_prog(ctx)
        r = oracle([(name, p['spec'])])[name]
        if r is None:
            continue
        p['expected'] = r
        p['nout'] = len(r)
        progs[name] = p
        write_prog(a.dir, name, p)
    print('generated %d programs in %s (%d tries)' % (len(progs), a.dir, tries))


# ============================================================== run

def sh(cmd, timeout=60, env=ENV, cwd=None):
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout, env=env, cwd=cwd)
        return p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace'), time.time() - t0
    except subprocess.TimeoutExpired:
        return 'timeout', '', '', time.time() - t0


def first_error(text):
    for pat in (r'error\[E\d+\][^\n]*(?:\n[^\n]*){0,6}', r'error[^\n]*', r'Assertion[^\n]*', r'abort[^\n]*'):
        m = re.search(pat, text)
        if m:
            s = m.group(0)
            m2 = re.search(r'\|\s*\^+[^\n]*', s)
            return (s.splitlines()[0] + (' :: ' + m2.group(0).strip() if m2 else ''))[:260]
    return text.strip()[-200:]


def printed(text):
    return [int(x) for x in re.findall(r'^(-?\d+)\s*$', text, re.M)]


def r_slangi(d, n, env_extra=None):
    p = json.load(open(os.path.join(d, n + '.json')))
    if 'static' in p['needs'] or 'switch' in p['needs']:
        return {'status': 'skip', 'msg': 'slangi has no statics / switch'}
    f = os.path.join(d, 'slangi', n + '.main.slang')
    env = dict(ENV, **(env_extra or {}))
    rc, o, e, _ = sh([BIN + '/slangi', f], env=env)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return {'status': 'error', 'msg': 'slangi rc=%s %s' % (rc, first_error(e + o))}
    return {'status': 'ok', 'out': printed(o)}


def r_exe(d, n, env_extra=None):
    f = os.path.join(d, n + '.exe.slang')
    x = os.path.join(d, n + '.bin')
    env = dict(ENV, **(env_extra or {}))
    rc, o, e, _ = sh([BIN + '/slangc', f, '-experimental-feature', '-target', 'exe', '-o', x,
                      '-Xgenericcpp', '-I' + os.path.join(REPO, 'include')], env=env, timeout=120)
    if rc == 'timeout':
        return {'status': 'timeout', 'msg': 'slangc'}
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(e + o))}
    rc, o, e, _ = sh([x], timeout=30)
    if os.path.exists(x):
        os.remove(x)
    if rc == 'timeout':
        return {'status': 'timeout', 'msg': 'run'}
    if rc != 0:
        return {'status': 'error', 'msg': 'run rc=%s %s' % (rc, (e + o)[-200:])}
    return {'status': 'ok', 'out': printed(o)}


def r_metal(d, n, env_extra=None):
    f = os.path.join(d, n + '.comp.slang')
    m = os.path.join(d, n + '.metal')
    env = dict(ENV, **(env_extra or {}))
    rc, o, e, _ = sh([BIN + '/slangc', f, '-experimental-feature', '-target', 'metal', '-entry', 'computeMain',
                      '-stage', 'compute', '-o', m], env=env)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(e + o))}
    p = json.load(open(os.path.join(d, n + '.json')))
    spec = os.path.join(d, n + '.spec')
    nout = max(p['nout'], 1)
    words = [v & M32 for v in p['inputs']]
    msl = open(m).read()
    # buffer indices in MSL declaration order
    order = re.findall(r'\b(inBuf|outBuf)_\d*\s*\[\[buffer\((\d+)\)\]\]', msl)
    idxs = {nm: int(b) for nm, b in order}
    lines = []
    if 'inBuf' in idxs:
        lines.append('buf %d %d %s' % (idxs['inBuf'], len(words), ' '.join(map(str, words))))
    ob = idxs.get('outBuf', 1)
    lines.append('buf %d %d %s' % (ob, nout, ' '.join(['0'] * nout)))
    open(spec, 'w').write('\n'.join(lines) + '\n')
    rc, o, e, _ = sh([MTLRUN, m, 'computeMain', 'safe', spec], timeout=120)
    os.remove(spec)
    os.remove(m)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return {'status': 'error', 'msg': 'mtlrun rc=%s %s' % (rc, (e + o).strip()[:240])}
    m1 = re.search(r'^buffer\(%d\):(.*)$' % ob, o, re.M)
    if not m1:
        return {'status': 'error', 'msg': 'mtlrun: no buffer %d in output' % ob}
    vals = [int(x) for x in m1.group(1).split()]
    return {'status': 'ok', 'out': [v - (1 << 32) if v >= (1 << 31) else v for v in vals]}


def r_compile(d, n, target, env_extra=None):
    f = os.path.join(d, n + '.comp.slang')
    ext = {'hlsl': 'hlsl', 'glsl': 'comp', 'spirv': 'spv', 'wgsl': 'wgsl'}[target]
    o = os.path.join(d, '%s.%s' % (n, ext))
    extra = ['-profile', 'cs_6_2'] if target == 'hlsl' else []
    env = dict(ENV, **(env_extra or {}))
    if target == 'spirv':
        env['SLANG_RUN_SPIRV_VALIDATION'] = '1'
    rc, out_, err, _ = sh([BIN + '/slangc', f, '-experimental-feature', '-target', target, '-entry', 'computeMain',
                           '-stage', 'compute', '-o', o] + extra, env=env)
    if rc == 'timeout':
        res = {'status': 'timeout'}
    elif rc != 0:
        res = {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err + out_))}
    else:
        res = {'status': 'ok'}
        if target == 'hlsl':
            rc, out_, err, _ = sh(['dxc', '-T', 'cs_6_2', '-enable-16bit-types', '-E', 'computeMain', o, '-Fo', o + '.dxil'])
            if rc != 0:
                res = {'status': 'error', 'msg': 'dxc: ' + first_error(err + out_)}
        elif target == 'glsl':
            rc, out_, err, _ = sh(['glslangValidator', '-V', '--target-env', 'vulkan1.2', '-S', 'comp', o, '-o', o + '.spv'])
            if rc != 0:
                m = re.search(r'ERROR: [^\n]*', out_ + err)
                res = {'status': 'error', 'msg': 'glslang: ' + (m.group(0) if m else first_error(out_ + err))}
    for x in (o, o + '.dxil', o + '.spv'):
        if os.path.exists(x):
            os.remove(x)
    return res


LOCAL = {
    'slangi': r_slangi, 'exe': r_exe, 'metal': r_metal,
    'hlsl': lambda d, n, e=None: r_compile(d, n, 'hlsl', e), 'glsl': lambda d, n, e=None: r_compile(d, n, 'glsl', e),
    'spirv': lambda d, n, e=None: r_compile(d, n, 'spirv', e), 'wgsl': lambda d, n, e=None: r_compile(d, n, 'wgsl', e),
}
ST_TARGETS = ['cpu', 'llvm', 'vk']


def actual_result(path):
    txt = open(path, errors='replace').read()
    if not txt.startswith('type:'):
        return {'status': 'error', 'msg': first_error(txt)}
    return {'status': 'ok', 'out': [int(x) for x in re.findall(r'^\s*(-?\d+)\s*$', txt, re.M)]}


def run_slang_test(d, names, sub, jobs):
    td = os.path.join(TESTDIR, sub)
    os.makedirs(os.path.join(td, 'slang'), exist_ok=True)
    shutil.copy(FUNCTIONAL_SRC, os.path.join(td, 'slang', 'functional.slang'))
    for n in names:
        for form in ('comp', 'compc'):
            shutil.copy(os.path.join(d, '%s.%s.slang' % (n, form)), os.path.join(td, '%s_%s.slang' % (n, form)))
    rel = os.path.relpath(td, REPO)
    rc, o, e, _ = sh([BIN + '/slang-test', '-server-count', str(jobs), rel + '/'], timeout=120 * max(1, len(names)),
                     cwd=REPO)
    log = o + e
    open(os.path.join(d, 'slang-test.%s.log' % sub), 'w').write(log)
    results = {}
    for n in names:
        for form, pre in (('comp', 'st'), ('compc', 'stc')):
            base = '%s/%s_%s.slang' % (rel, n, form)
            for i, tg in enumerate(ST_TARGETS):
                tname = base if i == 0 else '%s.%d' % (base, i)
                key = '%s-%s' % (pre, tg)
                full = "'%s (%s)'" % (tname, tg)
                if re.search(r'^passed test: ' + re.escape(full), log, re.M):
                    results.setdefault(n, {})[key] = {'status': 'ok', 'out': 'expected'}
                    continue
                act = os.path.join(td, '%s_%s.slang%s.%s.actual.txt' % (n, form, '' if i == 0 else '.%d' % i, tg))
                if os.path.exists(act):
                    results.setdefault(n, {})[key] = actual_result(act)
                    continue
                if re.search(r'ignored test: ' + re.escape(full), log):
                    results.setdefault(n, {})[key] = {'status': 'skip', 'msg': 'ignored'}
                    continue
                results.setdefault(n, {})[key] = {'status': 'error', 'msg': 'no result'}
    shutil.rmtree(td)
    if os.path.isdir(TESTDIR) and not os.listdir(TESTDIR):
        os.rmdir(TESTDIR)
    return results


def one_st(d, n, key):
    pre, tg = key.split('-')
    form = 'comp' if pre == 'st' else 'compc'
    src = open(os.path.join(d, '%s.%s.slang' % (n, form))).read()
    lines = [l for l in src.splitlines() if not l.startswith('//TEST:')]
    p = json.load(open(os.path.join(d, n + '.json')))
    lines.insert(0, '//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type%s' % (
        tg, ' -Xslang -experimental-feature' if 'functional' in p['needs'] else ''))
    td = os.path.join(TESTDIR, 'one_%d' % os.getpid())
    os.makedirs(os.path.join(td, 'slang'), exist_ok=True)
    shutil.copy(FUNCTIONAL_SRC, os.path.join(td, 'slang', 'functional.slang'))
    f = os.path.join(td, '%s_%s.slang' % (n, form))
    open(f, 'w').write('\n'.join(lines) + '\n')
    rel = os.path.relpath(f, REPO)
    rc, o, e, _ = sh([BIN + '/slang-test', rel], timeout=120, cwd=REPO)
    act = f + '.%s.actual.txt' % tg
    if rc == 'timeout':
        res = {'status': 'timeout'}
    elif re.search(r'^passed test', o + e, re.M):
        res = {'status': 'ok', 'out': 'expected'}
    elif os.path.exists(act):
        res = actual_result(act)
        if res['status'] == 'error':
            res['msg'] = first_error(o + e + open(act, errors='replace').read())
    elif re.search(r'ignored test', o + e):
        res = {'status': 'skip', 'msg': 'ignored'}
    else:
        res = {'status': 'error', 'msg': first_error(o + e)}
    shutil.rmtree(td)
    if os.path.isdir(TESTDIR) and not os.listdir(TESTDIR):
        os.rmdir(TESTDIR)
    return res


def classify(p, res):
    if res['status'] in ('skip', 'timeout'):
        return res['status'], res.get('msg', '')
    if res['status'] == 'error':
        return 'error', res.get('msg', '')
    if 'out' not in res:
        return 'compiled', ''
    got = res['out']
    if got == 'expected':
        return 'agree', ''
    exp = p['expected']
    if len(got) != len(exp):
        return 'differ', 'printed %d values, expected %d' % (len(got), len(exp))
    bad = [i for i, (g, e) in enumerate(zip(got, exp)) if g != e]
    if not bad:
        return 'agree', ''
    return 'differ', 'values %s: got %s expected %s' % (bad[:4], [got[i] for i in bad[:4]], [exp[i] for i in bad[:4]])


def cmd_run(a):
    import concurrent.futures
    names = sorted(f[:-5] for f in os.listdir(a.dir) if f.endswith('.json') and not f.startswith('results'))
    if a.only:
        names = [n for n in names if n in a.only.split(',')]
    runners = a.runners.split(',')
    rpath = os.path.join(a.dir, 'results.json')
    results = collections.defaultdict(dict, json.load(open(rpath)) if os.path.exists(rpath) else {})
    local = [r for r in runners if r in LOCAL]
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as ex:
        futs = {ex.submit(LOCAL[r], a.dir, n): (n, r) for n in names for r in local}
        for fut in concurrent.futures.as_completed(futs):
            n, r = futs[fut]
            results[n][r] = fut.result()
    if 'st' in runners:
        for k in range(0, len(names), 40):
            chunk = names[k:k + 40]
            st = run_slang_test(a.dir, chunk, 'b%d_%d' % (os.getpid(), k), a.jobs)
            for n, rs in st.items():
                results[n].update(rs)
        for n in names:
            p = json.load(open(os.path.join(a.dir, n + '.json')))
            for key, res in list(results[n].items()):
                if not key.startswith('st'):
                    continue
                c, _ = classify(p, res)
                if c in ('agree', 'skip'):
                    continue
                again = one_st(a.dir, n, key)
                again['batch'] = res.get('msg', 'values differ')
                results[n][key] = again
    json.dump(results, open(rpath, 'w'), indent=1)
    cmd_report(a)


# ============================================================== shrink

def cmd_shrink(a):
    """Drop feature blocks while RUNNER still disagrees; write NAME_min into DIR."""
    p = json.load(open(os.path.join(a.dir, a.name + '.json')))
    runner = a.runner

    def build(keep):
        q = dict(p)
        q['body'] = [l for k in keep for l in p['block_lines'][k]]
        q['spec'] = '(prog (fns %s) (globals %s) (body %s))' % (
            ' '.join(p['fns']), ' '.join('(%s %s)' % tuple(g) for g in p['globs']),
            ' '.join(p['block_specs'][k] for k in keep))
        q['features'] = [p['features'][k] for k in keep] if len(p['features']) == p['nblocks'] else p['features']
        r = oracle([('x', q['spec'])])['x']
        if r is None:
            return None
        q['expected'] = r
        q['nout'] = len(r)
        return q

    def bad(q, nm):
        write_prog(a.dir, nm, q)
        if runner.startswith('st'):
            res = one_st(a.dir, nm, runner)
        else:
            res = LOCAL[runner](a.dir, nm)
        c, msg = classify(q, res)
        return c not in ('agree', 'skip'), (c, msg)

    keep = list(range(p['nblocks']))
    nm = a.name + '_min'
    q = build(keep)
    ok, info = bad(q, nm)
    if not ok:
        print('does not reproduce:', info)
        return
    changed = True
    while changed and len(keep) > 1:
        changed = False
        for k in list(keep):
            trial = [x for x in keep if x != k]
            q2 = build(trial)
            if q2 is None:
                continue
            ok2, info2 = bad(q2, nm)
            if ok2:
                keep, q, info, changed = trial, q2, info2, True
                break
    write_prog(a.dir, nm, q)
    print('kept blocks', keep, 'features', [p['features'][k] for k in keep], info)


# ============================================================== report

def cmd_report(a):
    rpath = os.path.join(a.dir, 'results.json')
    results = json.load(open(rpath))
    table = collections.defaultdict(collections.Counter)
    details = collections.defaultdict(list)
    for n, rs in sorted(results.items()):
        p = json.load(open(os.path.join(a.dir, n + '.json')))
        for r, res in rs.items():
            c, msg = classify(p, res)
            table[r][c] += 1
            if c not in ('agree', 'skip', 'compiled'):
                details[(r, c)].append((n, msg, p['features'], p['needs']))
    for r in sorted(table):
        print('%-8s %s' % (r, dict(table[r])))
    for (r, c), lst in sorted(details.items()):
        print('\n== %s %s (%d)' % (r, c, len(lst)))
        msgs = collections.Counter(re.sub(r'\d+', '#', m)[:150] for _, m, _, _ in lst)
        for m, k in msgs.most_common(12):
            ex = [n for n, mm, _, _ in lst if re.sub(r'\d+', '#', mm)[:150] == m][:3]
            print('  %3d  %s   e.g. %s' % (k, m, ex))
    if getattr(a, 'json', None):
        json.dump({r: dict(v) for r, v in table.items()}, open(a.json, 'w'), indent=1)


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd')
    g = sp.add_parser('gen')
    g.add_argument('dir')
    g.add_argument('--seed', type=int, default=1)
    g.add_argument('--count', type=int, default=50)
    g.add_argument('--features', default='',
                   help='pool of features to draw from (default all); "mutating" in the pool is always used')
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=4)
    r.add_argument('--runners', default='slangi,exe,st,metal,hlsl,glsl,spirv,wgsl')
    r.add_argument('--only', default='')
    r.add_argument('--json', default=None)
    s = sp.add_parser('shrink')
    s.add_argument('dir')
    s.add_argument('name')
    s.add_argument('runner')
    rp = sp.add_parser('report')
    rp.add_argument('dir')
    rp.add_argument('--json', default=None)
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'shrink': cmd_shrink, 'report': cmd_report}[a.cmd](a)


if __name__ == '__main__':
    main()

#!/usr/bin/env python3
"""Differential testing of Slang's structured control flow.

Generates random, deterministic (seeded) integer programs with nested `for`, `while`,
`do ... while`, `for(;;)`, `switch` (fall-through, `default` anywhere, empty cases, nested),
`break` / `continue` / labelled `break`, early `return`, `defer`, short-circuit `&&` / `||` / `?:`
whose operands call functions with side effects, `inout` / `out` parameters, and a struct and a
local array updated in loops. Every program is free of undefined and unspecified behaviour by
construction: only `uint` arithmetic, shift counts masked to 0..31, divisors forced odd, array
indices masked to 0..3, every variable initialised, loop trip counts bounded by 7, no recursion,
and no expression whose value depends on the order in which call arguments are evaluated.

The generator also evaluates each program itself (the "py" reference, which follows the spec's
statement rules: statements-*.md and expressions-operators.md at spec commit 969c10a), and each
program is written in four forms that share the same functions:

  NAME.main.slang   `void main()`, the four input vectors as literals; printed with printf
                    through a [noinline] helper (route around F53).   -> slangi, Lean (plain)
  NAME.exe.slang    the same with `export __extern_cpp int main()`.   -> slangc -target exe
  NAME.comp.slang   compute shader reading the inputs from a buffer.  -> slang-test cpu/llvm/vk,
                    Lean --compute, Metal (mtlrun), compile-only hlsl+dxc, glsl+glslang,
                    spirv (validated), wgsl, cuda
  NAME.compc.slang  compute shader with literal inputs (folding).     -> slang-test cpu/llvm/vk

Subcommands
  gen    --seed S --count N --out DIR [--profile mix|full|noswitch] [--size large|small]
  run    DIR [--jobs 5] [--runners LIST] [--no-slang-test]
  report DIR [DIR...]
  shrink DIR/NAME --runner R [--max-tries N]   shrink a disagreement for one runner
  one    FILE.slang --runner R  (run one hand-written program form through one runner)

Runner names: slangi, exe, lean, leanc, st-cpu, st-llvm, st-vk, stc-cpu, stc-llvm, stc-vk,
metal, hlsl, glsl, spirv, wgsl, cuda.
"""
import argparse
import concurrent.futures as cf
import copy
import glob
import json
import os
import random
import re
import shutil
import subprocess
import sys
import time

REPO = os.environ.get('SLANG_ROOT') or os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = REPO + '/build/Debug/bin'
LIB = REPO + '/build/Debug/lib'
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'flow')
INTERP = SCRATCH + '/ir-interp'          # snapshot of formal/.lake/build/bin/ir-interp
MTLRUN = SCRATCH + '/bin/mtlrun'         # built from formal/tools/mtlrun.m
TESTDIR = REPO + '/tests/lean-verify-flow'
M32 = 0xFFFFFFFF
NSETS = 4          # input vectors per program
NOUT = 7           # outputs per input vector: h, o0..o3, cnt, g0
ENV = dict(os.environ, DYLD_LIBRARY_PATH=LIB)
COMPILE_LIMIT = 60      # seconds; a compile that takes longer is the outcome 'compile-timeout'
SHRINK_LIMIT = int(os.environ.get('FLOW_SHRINK_LIMIT', '90'))
ST_LIMIT = 240          # seconds for one slang-test file with one target


# ============================================================== generator

class Ctx:
    def __init__(self, fn, rng, prof, helpers):
        self.fn = fn                    # 'run' | 'val' | 'out'
        self.rng = rng
        self.prof = prof
        self.helpers = helpers          # list of (name, kind) callable from here
        self.readable = []              # stack of lists of readable var names
        self.assignable = []            # stack of lists
        self.loops = 0                  # enclosing loops
        self.breakables = 0             # enclosing loops + switches
        self.labels = []
        self.depth = 0
        self.n = 0
        self.has_arr = fn == 'run'

    def fresh(self, p):
        self.n += 1
        return '%s%d' % (p, self.n)

    def rd(self):
        return [v for s in self.readable for v in s]

    def asg(self):
        return [v for s in self.assignable for v in s]


def gen_lit(r):
    c = r.random()
    if c < 0.6:
        return {'k': 'lit', 'v': r.randrange(0, 10)}
    if c < 0.85:
        return {'k': 'lit', 'v': r.randrange(0, 256)}
    return {'k': 'lit', 'v': r.randrange(0, 1 << 32)}


def gen_expr(c, d=0):
    r = c.rng
    x = r.random()
    if d >= 2 or x < 0.3:
        if r.random() < 0.65 and c.rd():
            return {'k': 'var', 'n': r.choice(c.rd())}
        if c.has_arr and r.random() < 0.3:
            return {'k': 'arr', 'i': gen_expr(c, 3)}
        return gen_lit(r)
    if x < 0.9:
        op = r.choice(['+', '-', '*', '^', '&', '|', '<<', '>>', '/', '%', '+', '^'])
        return {'k': 'bin', 'op': op, 'a': gen_expr(c, d + 1), 'b': gen_expr(c, d + 1)}
    return {'k': 'sel', 'c': gen_cond(c, d + 1, calls=False), 'a': gen_expr(c, d + 1), 'b': gen_expr(c, d + 1)}


def gen_call(c, d=0):
    r = c.rng
    vals = [h for h, k in c.helpers if k == 'val']
    if not vals:
        return None
    return {'k': 'call', 'f': r.choice(vals), 'a': gen_expr(c, 2), 'b': gen_expr(c, 2)}


def gen_cond(c, d=0, calls=True):
    r = c.rng
    x = r.random()
    if d < 2 and x < 0.35:
        return {'k': r.choice(['and', 'or']), 'a': gen_cond(c, d + 1, calls), 'b': gen_cond(c, d + 1, calls)}
    if d < 2 and x < 0.42:
        return {'k': 'not', 'a': gen_cond(c, d + 1, calls)}
    op = r.choice(['<', '<=', '>', '>=', '==', '!='])
    if calls and r.random() < 0.35:
        call = gen_call(c)
        if call is not None:
            if r.random() < 0.3:
                other = gen_call(c)
                call = {'k': 'sel', 'c': gen_cond(c, 2, calls=False), 'a': call, 'b': other}
            return {'k': 'cmp', 'op': op, 'a': {'k': 'bin', 'op': '&', 'a': call, 'b': {'k': 'lit', 'v': 7}},
                    'b': {'k': 'lit', 'v': r.randrange(0, 8)}}
    a = gen_expr(c, 1)
    b = gen_expr(c, 2) if r.random() < 0.5 else {'k': 'lit', 'v': r.randrange(0, 8)}
    if r.random() < 0.5:
        a = {'k': 'bin', 'op': '&', 'a': a, 'b': {'k': 'lit', 'v': r.choice([1, 3, 7, 15])}}
    return {'k': 'cmp', 'op': op, 'a': a, 'b': b}


def gen_bound(c):
    r = c.rng
    if r.random() < 0.3:
        return {'k': 'lit', 'v': r.randrange(0, 5)}
    return {'k': 'bin', 'op': '&', 'a': gen_expr(c, 1), 'b': {'k': 'lit', 'v': r.choice([1, 3, 7])}}


def gen_simple(c):
    """A statement with no control flow (also the body of a defer)."""
    r = c.rng
    x = r.random()
    asg = c.asg()
    if x < 0.3 and asg:
        return {'k': 'set', 'v': r.choice(asg), 'op': r.choice(['=', '+=', '^=', '*=', '+=']), 'e': gen_expr(c)}
    if x < 0.5:
        return {'k': 'hash', 'e': gen_expr(c)}
    if x < 0.65:
        return {'k': 'sto', 'i': r.randrange(4), 'e': gen_expr(c)}
    if x < 0.75 and c.has_arr:
        return {'k': 'aset', 'i': gen_expr(c, 2), 'e': gen_expr(c)}
    if x < 0.82 and c.prof.get('globals'):
        return {'k': 'glob', 'e': gen_expr(c)}
    if x < 0.9 and asg:
        return {'k': 'rdst', 'v': r.choice(asg)}
    return {'k': 'cnt'}


def gen_block(c, n=None, braced=True, allow_defer=True):
    """A list of statements; stops after an unconditional jump (no unreachable code)."""
    r = c.rng
    if n is None:
        n = r.randint(1, 4) if c.prof.get('size') == 'small' else r.randint(2, 5)
    c.readable.append([])
    c.assignable.append([])
    out = []
    for _ in range(n):
        s = gen_stmt(c, braced=braced, allow_defer=allow_defer)
        out.append(s)
        if s['k'] in ('brk', 'cont', 'ret'):
            break
    c.readable.pop()
    c.assignable.pop()
    return out


def gen_jump(c):
    r = c.rng
    opts = []
    if c.breakables:
        opts += ['brk', 'brk']
    if c.loops:
        opts += ['cont', 'cont']
    if c.labels:
        opts += ['lbrk']
    opts += ['ret']
    k = r.choice(opts)
    if k == 'brk':
        return {'k': 'brk', 'lab': None}
    if k == 'lbrk':
        return {'k': 'brk', 'lab': r.choice(c.labels)}
    if k == 'cont':
        return {'k': 'cont'}
    if c.fn == 'val':
        return {'k': 'ret', 'e': gen_expr(c)}
    return {'k': 'ret', 'e': None}


def gen_stmt(c, braced=True, allow_defer=True):
    r = c.rng
    p = c.prof
    x = r.random()
    deep = c.depth >= p['maxdepth']
    if not deep and x < 0.30:
        return gen_loop(c)
    if not deep and x < 0.42 and p.get('switch', True):
        return gen_switch(c)
    if not deep and x < 0.54:
        c.depth += 1
        s = {'k': 'if', 'c': gen_cond(c), 't': gen_block(c), 'e': gen_block(c) if r.random() < 0.4 else None}
        c.depth -= 1
        return s
    if x < 0.62 and (c.breakables or c.labels or c.fn != 'run' or r.random() < 0.3):
        # guarded jump
        return {'k': 'if', 'c': gen_cond(c), 't': [gen_jump(c)], 'e': None}
    if x < 0.68 and braced and allow_defer and p.get('defer', True):
        c.readable.append([])
        b = [gen_simple(c) for _ in range(r.randint(1, 2))]
        c.readable.pop()
        return {'k': 'defer', 'b': b}
    if x < 0.74 and braced:
        v = c.fresh('t')
        s = {'k': 'decl', 'v': v, 'e': gen_expr(c)}
        c.readable[-1].append(v)
        c.assignable[-1].append(v)
        return s
    if x < 0.82 and c.asg():
        if r.random() < 0.5 and any(k == 'out' for _, k in c.helpers):
            f = r.choice([h for h, k in c.helpers if k == 'out'])
            return {'k': 'ocall', 'f': f, 'a': gen_expr(c, 1), 'v': r.choice(c.asg())}
        call = gen_call(c)
        if call is not None:
            if r.random() < 0.4:
                call = {'k': 'sel', 'c': gen_cond(c, 1, calls=r.random() < 0.3), 'a': call,
                        'b': gen_call(c) if r.random() < 0.7 else gen_expr(c, 1)}
            return {'k': 'set', 'v': r.choice(c.asg()), 'op': r.choice(['=', '+=', '^=']), 'e': call}
    return gen_simple(c)


def gen_loop(c):
    r = c.rng
    p = c.prof
    kind = r.choice(['for', 'for', 'while', 'do', 'inf'])
    v = c.fresh({'for': 'i', 'while': 'w', 'do': 'd', 'inf': 'k'}[kind])
    lab = c.fresh('L') if r.random() < 0.2 else None
    n = gen_bound(c)
    attr = None
    if p.get('attrs') and r.random() < (0.08 if p.get('size') == 'small' else 0.15):
        attr = r.choice(['[loop]', '[ForceUnroll]', '[MaxIters(8)]']) if n['k'] == 'lit' else r.choice(['[loop]', '[MaxIters(8)]'])
    c.depth += 1
    c.loops += 1
    c.breakables += 1
    if lab:
        c.labels.append(lab)
    c.readable.append([v])
    c.assignable.append([])
    b = gen_block(c)
    c.readable.pop()
    c.assignable.pop()
    if lab:
        c.labels.pop()
    c.depth -= 1
    c.loops -= 1
    c.breakables -= 1
    return {'k': kind, 'v': v, 'n': n, 'b': b, 'lab': lab, 'attr': attr}


def gen_switch(c):
    r = c.rng
    ngroups = r.randint(1, 4)
    maxlab = r.choice([3, 4, 6, 8])
    labels = list(range(maxlab))
    r.shuffle(labels)
    has_def = r.random() < 0.7
    defpos = r.randrange(ngroups) if has_def else -1
    groups = []
    c.depth += 1
    c.breakables += 1
    lab = c.fresh('S') if r.random() < 0.1 else None
    if lab:
        c.labels.append(lab)
    for g in range(ngroups):
        k = r.choice([1, 1, 1, 2, 3])
        ls = sorted([labels.pop() for _ in range(min(k, len(labels)))]) if labels else []
        isdef = g == defpos
        if not ls and not isdef:
            continue
        brace = r.random() < 0.35
        nb = r.randint(0, 3)
        body = gen_block(c, n=nb, braced=brace, allow_defer=brace)
        if not body or body[-1]['k'] not in ('brk', 'cont', 'ret'):
            e = r.random()
            if e < 0.55:
                body.append({'k': 'brk', 'lab': None})
            elif e < 0.65 and c.loops:
                body.append({'k': 'cont'})
            # else: fall through (non-trivial if body is not empty)
        groups.append({'labels': ls, 'def': isdef, 'b': body, 'brace': brace})
    if lab:
        c.labels.pop()
    c.depth -= 1
    c.breakables -= 1
    sel = {'k': 'bin', 'op': r.choice(['%', '&']), 'a': gen_expr(c, 1),
           'b': {'k': 'lit', 'v': maxlab if r.random() < 0.5 else maxlab + 1}}
    if sel['op'] == '&':
        sel['b'] = {'k': 'lit', 'v': r.choice([1, 3, 7])}
    return {'k': 'sw', 'e': sel, 'groups': groups, 'lab': lab}


def gen_function(name, kind, rng, prof, helpers):
    c = Ctx(kind, rng, prof, helpers)
    if kind == 'run':
        params = ['a0', 'a1', 'a2', 'a3']
        locs = ['v0', 'v1', 'v2', 'v3']
    else:
        params = ['x', 'y'] if kind == 'val' else ['x']
        locs = ['u0', 'u1']
    c.readable.append(params + locs)
    c.assignable.append(locs)
    init = []
    for i, v in enumerate(locs):
        init.append({'k': 'decl', 'v': v, 'e': {'k': 'var', 'n': params[i % len(params)]} if i < len(params) else gen_lit(rng)})
    small = prof.get('size') == 'small'
    body = gen_block(c, n=(rng.randint(3, 6) if small else rng.randint(4, 8)) if kind == 'run' else rng.randint(2, 5))
    if kind == 'out':
        body = [{'k': 'set', 'v': 'r', 'op': '=', 'e': {'k': 'lit', 'v': 0}}] + body
        # r is written last too, from a local, so the out value depends on the control flow
        body.append({'k': 'set', 'v': 'r', 'op': '^=', 'e': {'k': 'var', 'n': 'u0'}})
    if kind == 'val':
        if not body or body[-1]['k'] != 'ret':
            body.append({'k': 'ret', 'e': gen_expr(c)})
    return {'name': name, 'kind': kind, 'init': init, 'body': body}


def gen_program(seed, idx, profile, size='large'):
    rng = random.Random(seed * 100003 + idx)
    if profile == 'mix':
        profile = 'noswitch' if rng.random() < 0.3 else 'full'
    prof = {'maxdepth': rng.choice([2, 3, 4]), 'switch': profile != 'noswitch',
            'globals': profile == 'full' and rng.random() < 0.25, 'defer': True, 'attrs': True,
            'name': profile, 'size': size}
    helpers = []
    funcs = []
    for i in range(rng.randint(0, 3)):
        kind = 'val' if rng.random() < 0.7 else 'out'
        name = ('f%d' if kind == 'val' else 'p%d') % i
        hp = dict(prof, maxdepth=min(prof['maxdepth'], 2))
        funcs.append(gen_function(name, kind, rng, hp, list(helpers)))
        helpers.append((name, kind))
    run = gen_function('run', 'run', rng, prof, list(helpers))
    inputs = []
    for _ in range(NSETS):
        vec = []
        for _ in range(4):
            x = rng.random()
            vec.append(rng.randrange(0, 8) if x < 0.5 else rng.randrange(0, 256) if x < 0.75 else rng.randrange(0, 1 << 32))
        inputs.append(vec)
    return {'seed': seed, 'idx': idx, 'profile': prof, 'funcs': funcs, 'run': run, 'inputs': inputs}


# ============================================================== reference evaluator

class Brk(Exception):
    def __init__(self, lab):
        self.lab = lab


class Cont(Exception):
    pass


class Ret(Exception):
    def __init__(self, v):
        self.v = v


class TooLong(Exception):
    pass


class Ev:
    LIMIT = 60000

    def __init__(self, prog):
        self.funcs = {f['name']: f for f in prog['funcs']}
        self.steps = 0
        self.g0 = 0

    def tick(self):
        self.steps += 1
        if self.steps > self.LIMIT:
            raise TooLong()

    def expr(self, e, env):
        k = e['k']
        if k == 'lit':
            return e['v'] & M32
        if k == 'var':
            return env['vars'][e['n']]
        if k == 'arr':
            return env['arr'][self.expr(e['i'], env) & 3]
        if k == 'sel':
            return self.expr(e['a'], env) if self.cond(e['c'], env) else self.expr(e['b'], env)
        if k == 'call':
            a = self.expr(e['a'], env)
            b = self.expr(e['b'], env)
            return self.call(e['f'], [a, b], env['st'])
        a = self.expr(e['a'], env)
        b = self.expr(e['b'], env)
        op = e['op']
        if op == '+':
            return (a + b) & M32
        if op == '-':
            return (a - b) & M32
        if op == '*':
            return (a * b) & M32
        if op == '^':
            return a ^ b
        if op == '&':
            return a & b
        if op == '|':
            return a | b
        if op == '<<':
            return (a << (b & 31)) & M32
        if op == '>>':
            return a >> (b & 31)
        if op == '/':
            return a // (b | 1)
        if op == '%':
            return a % (b | 1)
        raise ValueError(op)

    def cond(self, c, env):
        k = c['k']
        if k == 'and':
            return self.cond(c['a'], env) and self.cond(c['b'], env)
        if k == 'or':
            return self.cond(c['a'], env) or self.cond(c['b'], env)
        if k == 'not':
            return not self.cond(c['a'], env)
        a = self.expr(c['a'], env)
        b = self.expr(c['b'], env)
        return {'<': a < b, '<=': a <= b, '>': a > b, '>=': a >= b, '==': a == b, '!=': a != b}[c['op']]

    def call(self, name, args, st):
        f = self.funcs[name]
        # inout/out are copy-in/copy-out; with no aliasing this equals by-reference
        vars_ = {}
        if f['kind'] == 'val':
            vars_['x'], vars_['y'] = args
        else:
            vars_['x'] = args[0]
            vars_['r'] = 0
        env = {'vars': vars_, 'st': st, 'arr': None}
        try:
            self.block(f['init'] + f['body'], env)
        except Ret as r:
            if f['kind'] == 'val':
                return r.v
            return vars_['r']
        if f['kind'] == 'val':
            raise ValueError('missing return')
        return vars_['r']

    def simple(self, s, env):
        k = s['k']
        st = env['st']
        V = env['vars']
        if k == 'set':
            v = self.expr(s['e'], env)
            old = V[s['v']]
            V[s['v']] = {'=': v, '+=': (old + v) & M32, '^=': old ^ v, '*=': (old * v) & M32}[s['op']]
        elif k == 'decl':
            V[s['v']] = self.expr(s['e'], env)
        elif k == 'hash':
            v = self.expr(s['e'], env)
            st['h'] = ((st['h'] ^ v) * 16777619) & M32
        elif k == 'sto':
            v = self.expr(s['e'], env)
            st['o'][s['i']] = (st['o'][s['i']] + v) & M32
        elif k == 'aset':
            i = self.expr(s['i'], env) & 3
            v = self.expr(s['e'], env)
            env['arr'][i] = (env['arr'][i] + v) & M32
        elif k == 'glob':
            v = self.expr(s['e'], env)
            self.g0 = (self.g0 * 3 + v) & M32
        elif k == 'rdst':
            V[s['v']] = V[s['v']] ^ st['h']
        elif k == 'cnt':
            st['cnt'] = (st['cnt'] + 1) & M32
        elif k == 'ocall':
            a = self.expr(s['a'], env)
            V[s['v']] = self.call(s['f'], [a], st)
        else:
            raise ValueError(k)

    def block(self, stmts, env):
        deferred = []
        try:
            for s in stmts:
                if s['k'] == 'defer':
                    deferred.append(s['b'])
                else:
                    self.stmt(s, env)
        finally:
            for d in reversed(deferred):
                for s in d:
                    self.tick()
                    self.simple(s, env)

    def loop_body(self, s, env, pre=None):
        """Run one iteration; returns 'break' or None."""
        try:
            if pre:
                pre()
            self.block(s['b'], env)
        except Cont:
            pass
        except Brk as b:
            if b.lab is None or b.lab == s['lab']:
                return 'break'
            raise
        return None

    def stmt(self, s, env):
        self.tick()
        k = s['k']
        V = env['vars']
        if k in ('set', 'decl', 'hash', 'sto', 'aset', 'glob', 'rdst', 'cnt', 'ocall'):
            return self.simple(s, env)
        if k == 'if':
            if self.cond(s['c'], env):
                self.block(s['t'], env)
            elif s['e'] is not None:
                self.block(s['e'], env)
            return
        if k == 'brk':
            raise Brk(s['lab'])
        if k == 'cont':
            raise Cont()
        if k == 'ret':
            raise Ret(self.expr(s['e'], env) if s['e'] is not None else None)
        if k == 'blk':
            return self.block(s['b'], env)
        v = s.get('v')
        if k == 'for':
            V[v] = 0
            while V[v] < self.expr(s['n'], env):
                self.tick()
                if self.loop_body(s, env) == 'break':
                    return
                V[v] = (V[v] + 1) & M32
            return
        if k == 'while':
            V[v] = self.expr(s['n'], env)
            while V[v] > 0:
                self.tick()

                def pre():
                    V[v] = (V[v] - 1) & M32
                if self.loop_body(s, env, pre) == 'break':
                    return
            return
        if k == 'do':
            V[v] = 0
            while True:
                self.tick()

                def pre():
                    V[v] = (V[v] + 1) & M32
                if self.loop_body(s, env, pre) == 'break':
                    return
                if not (V[v] < self.expr(s['n'], env)):
                    return
        if k == 'inf':
            V[v] = 0
            while True:
                self.tick()
                if V[v] >= self.expr(s['n'], env):
                    return

                def pre():
                    V[v] = (V[v] + 1) & M32
                if self.loop_body(s, env, pre) == 'break':
                    return
        if k == 'sw':
            x = self.expr(s['e'], env)
            start = None
            for i, g in enumerate(s['groups']):
                if x in g['labels']:
                    start = i
            if start is None:
                for i, g in enumerate(s['groups']):
                    if g['def']:
                        start = i
            if start is None:
                return
            # The switch body is one block: unbraced groups share it. Defers only occur in
            # braced groups (their own block), so the shared block needs no defer list.
            try:
                for g in s['groups'][start:]:
                    if g['brace']:
                        self.block(g['b'], env)
                    else:
                        for t in g['b']:
                            self.stmt(t, env)
            except Brk as b:
                if b.lab is None or b.lab == s['lab']:
                    return
                raise
            return
        raise ValueError(k)

    def run_set(self, prog, inp):
        st = {'h': 2166136261, 'o': [0, 0, 0, 0], 'cnt': 0}
        self.g0 = 0
        V = {'a0': inp[0], 'a1': inp[1], 'a2': inp[2], 'a3': inp[3]}
        env = {'vars': V, 'st': st, 'arr': [inp[0], inp[1], inp[2], inp[3]]}
        try:
            self.block(prog['run']['init'] + prog['run']['body'], env)
        except Ret:
            pass
        return [st['h']] + st['o'] + [st['cnt'], self.g0]


def evaluate(prog):
    ev = Ev(prog)
    out = []
    for inp in prog['inputs']:
        out += ev.run_set(prog, inp)
    return out, ev.steps


# ============================================================== emitter

def ex(e):
    k = e['k']
    if k == 'lit':
        return '%du' % e['v']
    if k == 'var':
        return e['n']
    if k == 'arr':
        return 'arr[(%s) & 3u]' % ex(e['i'])
    if k == 'call':
        return '%s(%s, %s, st)' % (e['f'], ex(e['a']), ex(e['b']))
    if k == 'sel':
        return '(%s ? %s : %s)' % (cx(e['c']), ex(e['a']), ex(e['b']))
    op = e['op']
    a, b = ex(e['a']), ex(e['b'])
    if op in ('<<', '>>'):
        return '(%s %s (%s & 31u))' % (a, op, b)
    if op in ('/', '%'):
        return '(%s %s (%s | 1u))' % (a, op, b)
    return '(%s %s %s)' % (a, op, b)


def cx(c):
    k = c['k']
    if k == 'and':
        return '(%s && %s)' % (cx(c['a']), cx(c['b']))
    if k == 'or':
        return '(%s || %s)' % (cx(c['a']), cx(c['b']))
    if k == 'not':
        return '!%s' % cx(c['a'])
    return '(%s %s %s)' % (ex(c['a']), c['op'], ex(c['b']))


def em_simple(s):
    k = s['k']
    if k == 'set':
        return '%s %s %s;' % (s['v'], s['op'], ex(s['e']))
    if k == 'decl':
        return 'uint %s = %s;' % (s['v'], ex(s['e']))
    if k == 'hash':
        return 'st.h = mixh(st.h, %s);' % ex(s['e'])
    if k == 'sto':
        return 'st.o[%d] += %s;' % (s['i'], ex(s['e']))
    if k == 'aset':
        return 'arr[(%s) & 3u] += %s;' % (ex(s['i']), ex(s['e']))
    if k == 'glob':
        return 'g0 = g0 * 3u + %s;' % ex(s['e'])
    if k == 'rdst':
        return '%s ^= st.h;' % s['v']
    if k == 'cnt':
        return 'st.cnt += 1u;'
    if k == 'ocall':
        return '%s(%s, %s, st);' % (s['f'], ex(s['a']), s['v'])
    raise ValueError(k)


def em_block(stmts, ind, out):
    for s in stmts:
        em_stmt(s, ind, out)


def em_stmt(s, ind, out):
    p = '    ' * ind
    k = s['k']
    if k == 'if':
        out.append(p + 'if (%s)' % cx(s['c']))
        out.append(p + '{')
        em_block(s['t'], ind + 1, out)
        out.append(p + '}')
        if s['e'] is not None:
            out.append(p + 'else')
            out.append(p + '{')
            em_block(s['e'], ind + 1, out)
            out.append(p + '}')
        return
    if k == 'brk':
        out.append(p + ('break %s;' % s['lab'] if s['lab'] else 'break;'))
        return
    if k == 'cont':
        out.append(p + 'continue;')
        return
    if k == 'ret':
        out.append(p + ('return %s;' % ex(s['e']) if s['e'] is not None else 'return;'))
        return
    if k == 'defer':
        if len(s['b']) == 1:
            out.append(p + 'defer ' + em_simple(s['b'][0]))
        else:
            out.append(p + 'defer { ' + ' '.join(em_simple(t) for t in s['b']) + ' }')
        return
    if k == 'blk':
        out.append(p + '{')
        em_block(s['b'], ind + 1, out)
        out.append(p + '}')
        return
    lab = (s['lab'] + ': ') if s.get('lab') else ''
    attr = (s['attr'] + ' ') if s.get('attr') else ''
    v = s.get('v')
    if k == 'for':
        out.append(p + '%s%sfor (uint %s = 0u; %s < %s; %s++)' % (lab, attr, v, v, ex(s['n']), v))
        out.append(p + '{')
        em_block(s['b'], ind + 1, out)
        out.append(p + '}')
        return
    if k == 'while':
        out.append(p + 'uint %s = %s;' % (v, ex(s['n'])))
        out.append(p + '%s%swhile (%s > 0u)' % (lab, attr, v))
        out.append(p + '{')
        out.append(p + '    %s--;' % v)
        em_block(s['b'], ind + 1, out)
        out.append(p + '}')
        return
    if k == 'do':
        out.append(p + 'uint %s = 0u;' % v)
        out.append(p + '%s%sdo' % (lab, attr))
        out.append(p + '{')
        out.append(p + '    %s++;' % v)
        em_block(s['b'], ind + 1, out)
        out.append(p + '} while (%s < %s);' % (v, ex(s['n'])))
        return
    if k == 'inf':
        out.append(p + 'uint %s = 0u;' % v)
        out.append(p + '%s%sfor (;;)' % (lab, attr))
        out.append(p + '{')
        out.append(p + '    if (%s >= %s) break;' % (v, ex(s['n'])))
        out.append(p + '    %s++;' % v)
        em_block(s['b'], ind + 1, out)
        out.append(p + '}')
        return
    if k == 'sw':
        out.append(p + '%sswitch (%s)' % (lab, ex(s['e'])))
        out.append(p + '{')
        for g in s['groups']:
            for l in g['labels']:
                out.append(p + 'case %du:' % l)
            if g['def']:
                out.append(p + 'default:')
            if g['brace']:
                # a jump at the end of a braced group stays inside the braces
                out.append(p + '    {')
                em_block(g['b'], ind + 2, out)
                out.append(p + '    }')
            else:
                em_block(g['b'], ind + 1, out)
        out.append(p + '}')
        return
    out.append(p + em_simple(s))


def em_function(f):
    out = []
    if f['kind'] == 'run':
        out.append('void run(uint a0, uint a1, uint a2, uint a3, inout State st)')
    elif f['kind'] == 'val':
        out.append('uint %s(uint x, uint y, inout State st)' % f['name'])
    else:
        out.append('void %s(uint x, out uint r, inout State st)' % f['name'])
    out.append('{')
    em_block(f['init'], 1, out)
    if f['kind'] == 'run':
        out.append('    uint arr[4] = { a0, a1, a2, a3 };')
    em_block(f['body'], 1, out)
    out.append('}')
    return '\n'.join(out)


def em_common(prog):
    out = ['struct State { uint h; uint o[4]; uint cnt; };',
           'uint mixh(uint h, uint v) { return (h ^ v) * 16777619u; }']
    if prog['profile'].get('globals'):
        out.append('static uint g0;')
    for f in prog['funcs']:
        out.append(em_function(f))
    out.append(em_function(prog['run']))
    g = 'g0 = 0u; ' if prog['profile'].get('globals') else ''
    gv = 'g0' if prog['profile'].get('globals') else '0u'
    out.append('void doOne(uint a0, uint a1, uint a2, uint a3, out uint res[%d])\n{\n'
               '    State st; st.h = 2166136261u; st.cnt = 0u;\n'
               '    st.o[0] = 0u; st.o[1] = 0u; st.o[2] = 0u; st.o[3] = 0u;\n'
               '    %srun(a0, a1, a2, a3, st);\n'
               '    res[0] = st.h; res[1] = st.o[0]; res[2] = st.o[1]; res[3] = st.o[2]; res[4] = st.o[3];\n'
               '    res[5] = st.cnt; res[6] = %s;\n}' % (NOUT, g, gv))
    return '\n'.join(out) + '\n'


def em_main(prog, exe=False):
    out = ['[noinline] void emit(uint v) { printf("%u\\n", v); }', em_common(prog)]
    out.append('export __extern_cpp int main()' if exe else 'void main()')
    out.append('{')
    out.append('    uint res[%d];' % NOUT)
    for inp in prog['inputs']:
        out.append('    doOne(%s, res);' % ', '.join('%du' % v for v in inp))
        out.append('    ' + ' '.join('emit(res[%d]);' % j for j in range(NOUT)))
    if exe:
        out.append('    return 0;')
    out.append('}')
    return '\n'.join(out) + '\n'


def em_compute(prog, expected, const=False, targets=('cpu', 'llvm', 'vk')):
    out = []
    for t in targets:
        out.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type' % t)
    words = ' '.join(str(v) for inp in prog['inputs'] for v in inp)
    out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=inBuf' % words)
    out.append('RWStructuredBuffer<uint> inBuf;')
    out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outBuf' % ' '.join(['0'] * (NSETS * NOUT)))
    out.append('RWStructuredBuffer<uint> outBuf;')
    out.append(em_common(prog))
    out.append('[numthreads(1,1,1)]')
    out.append('void computeMain()')
    out.append('{')
    out.append('    uint res[%d];' % NOUT)
    if const:
        for t, inp in enumerate(prog['inputs']):
            out.append('    doOne(%s, res);' % ', '.join('%du' % v for v in inp))
            out.append('    for (uint j = 0u; j < %du; j++) outBuf[%d + j] = res[j];' % (NOUT, t * NOUT))
    else:
        out.append('    for (uint t = 0u; t < %du; t++)' % NSETS)
        out.append('    {')
        out.append('        doOne(inBuf[t * 4u], inBuf[t * 4u + 1u], inBuf[t * 4u + 2u], inBuf[t * 4u + 3u], res);')
        out.append('        for (uint j = 0u; j < %du; j++) outBuf[t * %du + j] = res[j];' % (NOUT, NOUT))
        out.append('    }')
    out.append('}')
    if expected is not None:
        out.append('// CHECK: type: uint32_t')
        for v in expected:
            out.append('// CHECK-NEXT: {{^}}%d{{$}}' % v)
    return '\n'.join(out) + '\n'


def write_forms(prog, d, name):
    exp, steps = evaluate(prog)
    files = {
        'main': em_main(prog),
        'exe': em_main(prog, exe=True),
        'comp': em_compute(prog, exp),
        'compc': em_compute(prog, exp, const=True),
    }
    for k, v in files.items():
        with open(os.path.join(d, '%s.%s.slang' % (name, k)), 'w') as f:
            f.write(v)
    with open(os.path.join(d, name + '.json'), 'w') as f:
        json.dump({'prog': prog, 'expected': exp, 'steps': steps}, f)
    return exp


# ============================================================== features (for the report)

def features(prog):
    fs = set()

    def walk_e(e):
        if e is None:
            return
        k = e['k']
        if k == 'call':
            fs.add('call-in-expr')
        if k == 'sel':
            fs.add('?:')
            walk_c(e['c'])
            if e['a']['k'] == 'call' or e['b']['k'] == 'call':
                fs.add('?:-with-call')
        for key in ('a', 'b', 'i'):
            if key in e and isinstance(e[key], dict):
                walk_e(e[key])

    def walk_c(c):
        if c['k'] in ('and', 'or'):
            fs.add(c['k'])
            walk_c(c['a'])
            walk_c(c['b'])
        elif c['k'] == 'not':
            walk_c(c['a'])
        else:
            walk_e(c['a'])
            walk_e(c['b'])

    def walk(stmts, loopdepth, inswitch_in_loop):
        for s in stmts:
            k = s['k']
            fs.add(k)
            if k in ('for', 'while', 'do', 'inf'):
                if s.get('lab'):
                    fs.add('labelled-loop')
                if s.get('attr'):
                    fs.add('attr' + s['attr'])
                walk_e(s['n'])
                walk(s['b'], loopdepth + 1, False)
                if loopdepth + 1 >= 2:
                    fs.add('nested-loop')
            elif k == 'sw':
                walk_e(s['e'])
                for i, g in enumerate(s['groups']):
                    if g['def'] and i != len(s['groups']) - 1:
                        fs.add('default-not-last')
                    if len(g['labels']) > 1:
                        fs.add('empty-case')
                    if g['b'] and g['b'][-1]['k'] not in ('brk', 'cont', 'ret') and i != len(s['groups']) - 1:
                        fs.add('fallthrough')
                    walk(g['b'], loopdepth, loopdepth > 0)
            elif k == 'if':
                walk_c(s['c'])
                walk(s['t'], loopdepth, inswitch_in_loop)
                if s['e']:
                    walk(s['e'], loopdepth, inswitch_in_loop)
            elif k == 'cont' and inswitch_in_loop:
                fs.add('continue-in-switch')
            elif k == 'brk' and s['lab']:
                fs.add('labelled-break')
            elif k == 'ret' and loopdepth:
                fs.add('return-in-loop')
            elif k == 'defer':
                for t in s['b']:
                    if 'e' in t:
                        walk_e(t['e'])
            for key in ('e',):
                if k in ('set', 'decl', 'hash', 'sto', 'aset', 'glob') and isinstance(s.get(key), dict):
                    walk_e(s[key])
    for f in prog['funcs']:
        walk(f['body'], 0, False)
    walk(prog['run']['body'], 0, False)
    if prog['profile'].get('globals'):
        fs.add('global')
    return fs


# ============================================================== runners

def sh(cmd, timeout=120, env=ENV, cwd=None, stdin=None):
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout, env=env, cwd=cwd, input=stdin)
        return p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace'), time.time() - t0
    except subprocess.TimeoutExpired:
        return 'timeout', '', '', time.time() - t0


def actual_result(path):
    txt = open(path, errors='replace').read()
    other = path[:-4]          # slang-test also writes NAME.actual (the full result record)
    if os.path.exists(other):
        txt2 = open(other, errors='replace').read()
    else:
        txt2 = ''
    if not txt.startswith('type:'):
        return {'status': 'error', 'msg': st_error(txt + txt2, '')}
    return {'status': 'ok', 'out': nums(txt)}


def nums(text):
    return [int(x) for x in re.findall(r'^\s*(-?\d+)\s*$', text, re.M)]


def timeout_res(what, t):
    return {'status': 'timeout', 'msg': '%s did not finish in %d s' % (what, int(t))}


def first_error(text):
    for pat in (r'error\[?[A-Z]?\d*\]?[^\n]*', r'Assertion[^\n]*', r'Segmentation[^\n]*', r'internal error[^\n]*',
                r'[^\n]*VUID[^\n]*', r'[^\n]*invalid[^\n]*'):
        m = re.search(pat, text, re.I)
        if m:
            return m.group(0)[:200]
    return text.strip()[-200:]


def r_slangi(d, name):
    f = os.path.join(d, name + '.main.slang')
    rc, out, err, t = sh([BIN + '/slangi', f], timeout=COMPILE_LIMIT * 2)
    if rc == 'timeout':
        return timeout_res('slangi', COMPILE_LIMIT * 2)
    if rc != 0:
        return {'status': 'error', 'msg': 'rc=%s %s' % (rc, first_error(err + out))}
    return {'status': 'ok', 'out': nums(out)}


def r_exe(d, name):
    f = os.path.join(d, name + '.exe.slang')
    x = os.path.join(d, name + '.exe.bin')
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'exe', '-o', x], timeout=COMPILE_LIMIT * 2)
    if rc == 'timeout':
        return timeout_res('slangc -target exe', COMPILE_LIMIT * 2)
    if rc != 0 or not os.path.exists(x):
        errs = [l for l in err.splitlines() if 'error' in l.lower()]
        return {'status': 'error', 'msg': 'compile rc=%s %s' % (rc, (errs[0] if errs else err.strip()[-200:])[:200])}
    rc, out, err, t = sh([x], timeout=60)
    os.remove(x)
    if rc != 0:
        return {'status': 'error', 'msg': 'run rc=%s' % rc}
    return {'status': 'ok', 'out': nums(out)}


def lean_status(err):
    st = [l for l in err.splitlines() if l.startswith('IR-INTERP: ')]
    return st[-1][len('IR-INTERP: '):] if st else 'crash: ' + err[-200:]


def r_lean(d, name):
    f = os.path.join(d, name + '.main.slang')
    stem = os.path.join(d, name + '.main')
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'slangvm', '-entry', 'main', '-stage', 'dispatch',
                          '-o', stem + '.vm', '-dump-ir-after', 'checkUnevaluableConstExprInsts'], timeout=120)
    # The dump is written before VM bytecode generation, so the IR exists even when slangi's
    # bytecode generator later rejects an instruction (switch, globals); Lean still runs it.
    if 'AFTER checkUnevaluableConstExprInsts' not in err:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    with open(stem + '.ir', 'w') as fh:
        fh.write(err)
    rc, out, err, t = sh([INTERP, stem + '.ir'], timeout=300)
    s = lean_status(err)
    if not s.startswith('ok'):
        return {'status': 'blocked', 'msg': s[:200]}
    os.remove(stem + '.ir')
    for x in (stem + '.vm',):
        if os.path.exists(x):
            os.remove(x)
    return {'status': 'ok', 'out': nums(out)}


def r_leanc(d, name):
    """Lean --compute on the run-time-input compute form (IR as ir_diff.py --cpu dumps it)."""
    f = os.path.join(d, name + '.comp.slang')
    stem = os.path.join(d, name + '.comp')
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'cpp', '-entry', 'computeMain', '-stage', 'compute',
                          '-matrix-layout-row-major', '-o', stem + '.cpp',
                          '-dump-ir-after', 'checkUnevaluableConstExprInsts'], timeout=120)
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    with open(stem + '.ir', 'w') as fh:
        fh.write(err)
    prog = json.load(open(os.path.join(d, name + '.json')))['prog']
    words = [v for inp in prog['inputs'] for v in inp]
    bind = 'dispatch 1 1 1\ntyped 1\nbuffer inBuf 0 4 %s\nbuffer outBuf 1 4 %s\n' % (
        ' '.join(map(str, words)), ' '.join(['0'] * (NSETS * NOUT)))
    with open(stem + '.bind', 'w') as fh:
        fh.write(bind)
    rc, out, err, t = sh([INTERP, stem + '.ir', '--compute', stem + '.bind'], timeout=300)
    s = lean_status(err)
    if not s.startswith('ok'):
        return {'status': 'blocked', 'msg': s[:200]}
    for x in (stem + '.ir', stem + '.cpp', stem + '.bind'):
        if os.path.exists(x):
            os.remove(x)
    return {'status': 'ok', 'out': nums(out)}


def r_metal(d, name):
    f = os.path.join(d, name + '.comp.slang')
    m = os.path.join(d, name + '.comp.metal')
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'metal', '-entry', 'computeMain', '-stage', 'compute',
                          '-o', m], timeout=120)
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    prog = json.load(open(os.path.join(d, name + '.json')))['prog']
    words = [v for inp in prog['inputs'] for v in inp]
    # buffer indices in declaration order (inBuf 0, outBuf 1), as tools/mtl_mkspec.py does
    spec = os.path.join(d, name + '.comp.spec')
    with open(spec, 'w') as fh:
        fh.write('buf 0 %d %s\nbuf 1 %d %s\n' % (len(words), ' '.join(str(w if w < 2**31 else w - 2**32) for w in words),
                                                 NSETS * NOUT, ' '.join(['0'] * (NSETS * NOUT))))
    rc, out, err, t = sh([MTLRUN, m, 'computeMain', 'safe', spec], timeout=120)
    if rc != 0:
        return {'status': 'error', 'msg': 'mtlrun rc=%s %s' % (rc, (err + out).strip()[:200])}
    # mtlrun prints every buffer as signed words; take the last buffer
    m1 = re.search(r'^buffer\(1\):(.*)$', out, re.M)
    vals = [int(x) & M32 for x in m1.group(1).split()] if m1 else []
    os.remove(m)
    os.remove(spec)
    return {'status': 'ok', 'out': vals}


def r_compile(d, name, target):
    f = os.path.join(d, name + '.comp.slang')
    ext = {'hlsl': 'hlsl', 'glsl': 'comp', 'spirv': 'spv', 'wgsl': 'wgsl', 'cuda': 'cu'}[target]
    o = os.path.join(d, '%s.comp.%s' % (name, ext))
    extra = ['-profile', 'cs_6_0'] if target == 'hlsl' else []
    env = dict(ENV, SLANG_RUN_SPIRV_VALIDATION='1') if target == 'spirv' else ENV
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', target, '-entry', 'computeMain', '-stage', 'compute', '-o', o]
                         + extra, timeout=COMPILE_LIMIT, env=env)
    if rc == 'timeout':
        return timeout_res('slangc -target ' + target, COMPILE_LIMIT)
    warns = sorted(set(re.findall(r'warning\[?(E?\d+)\]?', err)))
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err)), 'warn': warns}
    res = {'status': 'ok', 'warn': warns}
    if target == 'hlsl':
        rc, out, err, t = sh(['dxc', '-T', 'cs_6_0', '-E', 'computeMain', o, '-Fo', o + '.dxil'], timeout=120)
        if rc == 'timeout':
            res = {'status': 'timeout', 'msg': 'dxc did not finish in 120 s', 'warn': warns}
        elif rc != 0:
            res = {'status': 'error', 'msg': 'dxc: ' + first_error(err + out), 'warn': warns}
    elif target == 'glsl':
        rc, out, err, t = sh(['glslangValidator', '-V', '--target-env', 'vulkan1.2', '-S', 'comp', o,
                              '-o', o + '.spv'], timeout=120)
        if rc != 0:
            res = {'status': 'error', 'msg': 'glslang: ' + first_error(out + err), 'warn': warns}
    elif target == 'wgsl':
        txt = open(o).read()
        if re.search(r'ptr<\s*,', txt):
            res = {'status': 'error', 'msg': 'invalid WGSL text', 'warn': warns}
    for x in (o, o + '.dxil', o + '.spv'):
        if os.path.exists(x):
            os.remove(x)
    return res


LOCAL_RUNNERS = {
    'slangi': r_slangi, 'exe': r_exe, 'lean': r_lean, 'leanc': r_leanc, 'metal': r_metal,
    'hlsl': lambda d, n: r_compile(d, n, 'hlsl'), 'glsl': lambda d, n: r_compile(d, n, 'glsl'),
    'spirv': lambda d, n: r_compile(d, n, 'spirv'), 'wgsl': lambda d, n: r_compile(d, n, 'wgsl'),
    'cuda': lambda d, n: r_compile(d, n, 'cuda'),
}
ST_TARGETS = ['cpu', 'llvm', 'vk']


def spirv_screen(d, n, form):
    """True when `slangc -target spirv` finishes within COMPILE_LIMIT for this form; the result
    is cached in NAME.FORM.spvscreen so repeated runs do not pay for a slow compile again."""
    cache = os.path.join(d, '%s.%s.spvscreen' % (n, form))
    if os.path.exists(cache):
        return open(cache).read().split()[0] == 'ok'
    f = os.path.join(d, '%s.%s.slang' % (n, form))
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'spirv', '-entry', 'computeMain', '-stage', 'compute',
                          '-o', f + '.screen.spv'], timeout=COMPILE_LIMIT)
    if os.path.exists(f + '.screen.spv'):
        os.remove(f + '.screen.spv')
    v = 'timeout' if rc == 'timeout' else 'ok'
    open(cache, 'w').write(v + ' %.1f\n' % t)
    return v == 'ok'


def run_slang_test(d, names, sub, jobs):
    """Copy comp/compc forms into tests/lean-verify-flow/SUB/, run slang-test once, collect.
    A form whose SPIR-V compile exceeds COMPILE_LIMIT is written without its vk line and its vk
    result is the outcome 'timeout'."""
    td = os.path.join(TESTDIR, sub)
    os.makedirs(td, exist_ok=True)
    results = {}
    novk = set()
    with cf.ThreadPoolExecutor(jobs) as pool:
        futs = {pool.submit(spirv_screen, d, n, form): (n, form) for n in names for form in ('comp', 'compc')}
        for fu in cf.as_completed(futs):
            if not fu.result():
                novk.add(futs[fu])
    for n in names:
        meta = json.load(open(os.path.join(d, n + '.json')))
        for form, pre in (('comp', 'st'), ('compc', 'stc')):
            tg = ('cpu', 'llvm') if (n, form) in novk else ('cpu', 'llvm', 'vk')
            if (n, form) in novk:
                results.setdefault(n, {})['%s-vk' % pre] = timeout_res('slangc -target spirv (prescreen)', COMPILE_LIMIT)
            src = em_compute(meta['prog'], meta['expected'], const=(form == 'compc'), targets=tg)
            open(os.path.join(td, '%s_%s.slang' % (n, form)), 'w').write(src)
    rel = os.path.relpath(td, REPO)
    rc, out, err, t = sh([BIN + '/slang-test', '-server-count', str(jobs), rel + '/'], timeout=7200, cwd=REPO)
    log = out + err
    with open(os.path.join(d, 'slang-test.%s.log' % sub), 'w') as fh:
        fh.write(log)
    for n in names:
        for form, pre in (('comp', 'st'), ('compc', 'stc')):
            base = '%s/%s_%s.slang' % (rel, n, form)
            for i, tg in enumerate(ST_TARGETS):
                tname = base if i == 0 else '%s.%d' % (base, i)
                key = '%s-%s' % (pre, tg)
                if (n, form) in novk and tg == 'vk':
                    continue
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
    # Every non-agreeing result is re-run alone, one target per file (slang-test's own log is then
    # unambiguous); the batch result is kept as `batch` so flaky batch failures stay visible.
    for n in names:
        meta = json.load(open(os.path.join(d, n + '.json')))
        for pre in ('st', 'stc'):
            for tg in ST_TARGETS:
                key = '%s-%s' % (pre, tg)
                res = results.get(n, {}).get(key)
                if res is None or res.get('out') == 'expected' or res.get('status') == 'timeout':
                    continue
                again = one_runner(d, n, key)
                again['batch'] = res.get('msg') or ('values differ' if res.get('status') == 'ok' else res.get('status'))
                if tg == 'vk' and 'redefinition of' in again.get('msg', ''):
                    # MoltenVK's SPIRV-Cross rejects DebugValue of OpUndef (see report); without
                    # debug info the same program runs, so record that result and the reason.
                    g0 = one_runner(d, n, key, '-g0')
                    g0['g0_after'] = again['msg']
                    again = g0
                    again['batch'] = res.get('msg', '')
                results[n][key] = again
    return results


def st_error(log, tg):
    """The most specific error line slang-test printed for target `tg`."""
    keys = [r'Unsupported instruction[^\n]*', r'error: line \d+:[^\n]*', r'program_source:\d+:\d+: error:[^\n]*',
            r'error\[E\d+\][^\n]*', r'VK_ERROR[^\n]*', r'Assertion[^\n]*', r'error :[^\n]*', r'CHECK[^\n]*not found[^\n]*']
    for k in keys:
        m = re.search(k, log)
        if m:
            return m.group(0)[:200]
    return 'no result: ' + log.strip()[-150:]


def run_dir(d, runners, jobs, slang_test=True, redo=()):
    names = sorted(os.path.basename(p)[:-5] for p in glob.glob(os.path.join(d, 'p*.json')))
    results = {}
    rpath = os.path.join(d, 'results.json')
    if os.path.exists(rpath):
        results = json.load(open(rpath))
    for n in results:
        for r in redo:
            results[n].pop(r, None)
    tasks = [(n, r) for n in names for r in runners if r in LOCAL_RUNNERS and r not in results.get(n, {})]
    with cf.ThreadPoolExecutor(jobs) as pool:
        futs = {pool.submit(LOCAL_RUNNERS[r], d, n): (n, r) for n, r in tasks}
        for fu in cf.as_completed(futs):
            n, r = futs[fu]
            try:
                results.setdefault(n, {})[r] = fu.result()
            except Exception as e:  # harness failure, recorded rather than hidden
                results.setdefault(n, {})[r] = {'status': 'harness', 'msg': repr(e)[:200]}
    if slang_test and any(r.startswith('st') for r in runners):
        todo = [n for n in names if 'st-cpu' not in results.get(n, {})]
        if todo:
            sub = os.path.basename(os.path.abspath(d))
            for n, v in run_slang_test(d, todo, sub, jobs).items():
                results.setdefault(n, {}).update(v)
    with open(rpath, 'w') as fh:
        json.dump(results, fh, indent=1)
    return results


# ============================================================== classification

def classify(d, n, r, res, expected):
    """Return (verdict, detail): agree | disagree | blocked | compile-error | skip | ok (compile-only)."""
    s = res['status']
    if s == 'skip':
        return 'skip', res.get('msg', '')
    if s in ('error', 'harness'):
        if 'rc=timeout' in res.get('msg', ''):
            return 'timeout', res.get('msg', '')
        return 'error', res.get('msg', '')
    if s == 'blocked':
        return 'blocked', res.get('msg', '')
    if s == 'timeout':
        return 'timeout', res.get('msg', '')
    if 'out' not in res:
        return 'ok', ''
    out = expected if res['out'] == 'expected' else res['out']
    if out == expected:
        return 'agree', ''
    bad = [i for i in range(max(len(out), len(expected))) if i >= len(out) or i >= len(expected) or out[i] != expected[i]]
    sets = sorted(set(i // NOUT for i in bad))
    return 'disagree', 'sets %s, first slot %d: got %s want %s' % (
        sets, bad[0], out[bad[0]] if bad[0] < len(out) else None, expected[bad[0]] if bad[0] < len(expected) else None)


def signature(r, verdict, detail):
    """Normalise an error message to a short key for grouping."""
    if verdict not in ('error', 'blocked', 'timeout'):
        return verdict
    s = detail
    s = re.sub(r'/[^\s:]*/', '', s)
    s = re.sub(r'\b\d+\b', 'N', s)
    s = re.sub(r"'[^']*'", "'X'", s)
    s = re.sub(r'%\w+', '%X', s)
    return s[:120]


def report(dirs, out=sys.stdout):
    tot = {}
    sigs = {}
    per_seed = {}
    feats_bad = {}
    for d in dirs:
        rpath = os.path.join(d, 'results.json')
        if not os.path.exists(rpath):
            continue
        results = json.load(open(rpath))
        for n, rr in sorted(results.items()):
            meta = json.load(open(os.path.join(d, n + '.json')))
            exp = meta['expected']
            fs = features(meta['prog'])
            for r, res in rr.items():
                v, det = classify(d, n, r, res, exp)
                tot.setdefault(r, {}).setdefault(v, 0)
                tot[r][v] += 1
                ps = per_seed.setdefault((os.path.basename(d), r), {})
                ps[v] = ps.get(v, 0) + 1
                if v in ('disagree', 'error', 'blocked', 'timeout'):
                    key = (r, signature(r, v, det))
                    sigs.setdefault(key, []).append('%s/%s %s' % (os.path.basename(d), n, det[:80] if v == 'disagree' else ''))
                    if v == 'disagree':
                        for f in fs:
                            feats_bad.setdefault(r, {}).setdefault(f, 0)
                            feats_bad[r][f] += 1
    order = ['lean', 'leanc', 'slangi', 'exe', 'st-cpu', 'st-llvm', 'st-vk', 'stc-cpu', 'stc-llvm', 'stc-vk',
             'metal', 'hlsl', 'glsl', 'spirv', 'wgsl', 'cuda']
    print('## totals per runner (programs; each covers %d input vectors)' % NSETS, file=out)
    for r in order:
        if r in tot:
            print('  %-9s %s' % (r, ', '.join('%s %d' % kv for kv in sorted(tot[r].items()))), file=out)
    print('\n## per seed directory', file=out)
    for (sd, r), v in sorted(per_seed.items()):
        print('  %-12s %-9s %s' % (sd, r, ', '.join('%s %d' % kv for kv in sorted(v.items()))), file=out)
    print('\n## problem signatures', file=out)
    for (r, s), lst in sorted(sigs.items(), key=lambda kv: (kv[0][0], -len(kv[1]))):
        print('  [%s] %dx  %s' % (r, len(lst), s), file=out)
        for x in lst[:4]:
            print('        %s' % x, file=out)
    print('\n## features of programs that disagree, per runner', file=out)
    for r, fsd in sorted(feats_bad.items()):
        print('  %s: %s' % (r, ', '.join('%s %d' % kv for kv in sorted(fsd.items(), key=lambda kv: -kv[1]))), file=out)


# ============================================================== shrinking

def stmt_lists(prog):
    """Every statement list in the program, as (owner, key) pairs that can be edited in place."""
    lists = []

    def walk(lst):
        lists.append(lst)
        for s in lst:
            k = s['k']
            if k == 'if':
                walk(s['t'])
                if s['e'] is not None:
                    walk(s['e'])
            elif k in ('for', 'while', 'do', 'inf', 'blk'):
                walk(s['b'])
            elif k == 'sw':
                for g in s['groups']:
                    walk(g['b'])
            elif k == 'defer':
                walk(s['b'])
    for f in prog['funcs']:
        walk(f['body'])
    walk(prog['run']['body'])
    return lists


def valid(prog):
    """Static checks the emitter relies on: jumps have targets, `val` functions end with return,
    no defer in an unbraced switch group, declared variables exist before use is not checked
    (the compiler rejects such a candidate, which the shrink predicate then refuses)."""
    ok = [True]

    def walk(lst, loops, brk, labels, fn, unbraced_sw=False):
        for s in lst:
            k = s['k']
            if k == 'brk' and (brk == 0 if s['lab'] is None else s['lab'] not in labels):
                ok[0] = False
            if k == 'cont' and loops == 0:
                ok[0] = False
            if k == 'defer' and unbraced_sw:
                ok[0] = False
            if k == 'if':
                walk(s['t'], loops, brk, labels, fn)
                if s['e'] is not None:
                    walk(s['e'], loops, brk, labels, fn)
            elif k in ('for', 'while', 'do', 'inf'):
                walk(s['b'], loops + 1, brk + 1, labels + ([s['lab']] if s['lab'] else []), fn)
            elif k == 'sw':
                for g in s['groups']:
                    walk(g['b'], loops, brk + 1, labels + ([s['lab']] if s['lab'] else []), fn, not g['brace'])
    for f in prog['funcs']:
        walk(f['body'], 0, 0, [], f['kind'])
        if f['kind'] == 'val' and (not f['body'] or f['body'][-1]['k'] != 'ret'):
            ok[0] = False
    walk(prog['run']['body'], 0, 0, [], 'run')
    return ok[0]


def candidates(prog):
    """Yield smaller programs, biggest cuts first."""
    # 1. drop input vectors
    if len(prog['inputs']) > 1:
        for i in range(len(prog['inputs'])):
            p = copy.deepcopy(prog)
            p['inputs'] = [prog['inputs'][i]]
            yield p
    # 2. drop helpers
    for i in range(len(prog['funcs'])):
        p = copy.deepcopy(prog)
        del p['funcs'][i]
        yield p
    # 3. drop globals
    if prog['profile'].get('globals'):
        p = copy.deepcopy(prog)
        p['profile']['globals'] = False

        def strip(lst):
            lst[:] = [s for s in lst if s['k'] != 'glob']
            for s in lst:
                for key in ('t', 'e', 'b'):
                    if isinstance(s.get(key), list):
                        strip(s[key])
                if s['k'] == 'sw':
                    for g in s['groups']:
                        strip(g['b'])
        for f in p['funcs'] + [p['run']]:
            strip(f['body'])
        yield p
    # 4a. delete chunks (halves, then quarters) of long statement lists
    nlists = len(stmt_lists(prog))
    for parts in (2, 4):
        for li in range(nlists):
            n = len(stmt_lists(prog)[li])
            if n < parts:
                continue
            step = (n + parts - 1) // parts
            for st in range(0, n, step):
                p = copy.deepcopy(prog)
                del stmt_lists(p)[li][st:st + step]
                yield p
    # 4b. per statement list: delete one statement; replace a compound by its body
    for li in range(nlists):
        n = len(stmt_lists(prog)[li])
        for si in range(n - 1, -1, -1):
            p = copy.deepcopy(prog)
            lst = stmt_lists(p)[li]
            s = lst[si]
            del lst[si]
            yield p
            k = s['k']
            subs = []
            if k == 'if':
                subs = [s['t']] + ([s['e']] if s['e'] is not None else [])
            elif k in ('for', 'while', 'do', 'inf', 'blk'):
                subs = [s['b']]
            elif k == 'sw':
                subs = [g['b'] for g in s['groups']]
            for b in subs:
                p = copy.deepcopy(prog)
                lst = stmt_lists(p)[li]
                lst[si:si + 1] = copy.deepcopy(b)
                yield p
            if k == 'if' and s['e'] is not None:
                p = copy.deepcopy(prog)
                stmt_lists(p)[li][si]['e'] = None
                yield p
            if k == 'sw':
                for gi in range(len(s['groups'])):
                    p = copy.deepcopy(prog)
                    del stmt_lists(p)[li][si]['groups'][gi]
                    yield p
                    p = copy.deepcopy(prog)
                    g = stmt_lists(p)[li][si]['groups'][gi]
                    if len(g['labels']) > 1:
                        g['labels'] = g['labels'][:1]
                        yield p
                    p = copy.deepcopy(prog)
                    g = stmt_lists(p)[li][si]['groups'][gi]
                    if g['brace']:
                        g['brace'] = False
                        yield p
            if k in ('for', 'while', 'do', 'inf', 'sw') and s.get('lab'):
                p = copy.deepcopy(prog)
                stmt_lists(p)[li][si]['lab'] = None
                yield p
            if k in ('for', 'while', 'do', 'inf') and s.get('attr'):
                p = copy.deepcopy(prog)
                stmt_lists(p)[li][si]['attr'] = None
                yield p
            if k in ('for', 'while', 'do', 'inf', 'sw', 'if', 'set', 'decl', 'hash', 'sto'):
                # simplify expressions to a literal
                for key in ('n', 'e', 'c'):
                    if isinstance(s.get(key), dict) and s[key]['k'] not in ('lit', 'var'):
                        p = copy.deepcopy(prog)
                        t = stmt_lists(p)[li][si]
                        if key == 'c':
                            for lit in (0, 5):
                                p = copy.deepcopy(prog)
                                stmt_lists(p)[li][si]['c'] = {'k': 'cmp', 'op': '<', 'a': {'k': 'lit', 'v': lit}, 'b': {'k': 'lit', 'v': 3}}
                                yield p
                            for side in ('a', 'b'):
                                if s['c']['k'] in ('and', 'or'):
                                    p = copy.deepcopy(prog)
                                    stmt_lists(p)[li][si]['c'] = copy.deepcopy(s['c'][side])
                                    yield p
                        elif key == 'e' and k == 'sw':
                            for lit in range(0, 9):
                                p = copy.deepcopy(prog)
                                stmt_lists(p)[li][si]['e'] = {'k': 'lit', 'v': lit}
                                yield p
                        else:
                            t[key] = {'k': 'lit', 'v': 1}
                            yield p


def size(prog):
    return len(json.dumps(prog))


def shrink(path, runner, max_tries, pattern=None):
    d = os.path.dirname(path)
    name = os.path.basename(path)
    meta = json.load(open(path + '.json'))
    prog = meta['prog']
    wd = os.path.join(SCRATCH, 'shrinkwork', str(os.getpid()))
    os.makedirs(wd, exist_ok=True)
    tries = [0]
    outdir = os.path.join(SCRATCH, 'repro')
    base = os.path.join(outdir, 'shrunk-%s-%s' % (name, runner.replace(':', '_')))

    def interesting(p):
        if not valid(p):
            return False
        try:
            exp, _ = evaluate(p)
        except (TooLong, KeyError, IndexError, ValueError):
            return False
        tries[0] += 1
        nm = 'q%d' % tries[0]
        write_forms(p, wd, nm)
        if runner == 'spirv-timeout':
            # predicate: plain `slangc -target spirv` (no validation) does not finish in SHRINK_LIMIT
            f = os.path.join(wd, nm + '.comp.slang')
            rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'spirv', '-entry', 'computeMain', '-stage',
                                  'compute', '-o', f + '.spv'], timeout=SHRINK_LIMIT)
            for fpath in glob.glob(os.path.join(wd, nm + '.*')):
                os.remove(fpath)
            return rc == 'timeout'
        if runner.startswith('crash:'):
            # predicate `crash:FORM:TARGET:OPTS` (OPTS space-separated, may be empty): slangc dies on
            # a signal (negative return code from subprocess, or 128+signal from a shell wrapper)
            _, form, tgt, opts = runner.split(':', 3)
            f = os.path.join(wd, nm + '.' + form + '.slang')
            rc, out, err, t = sh([BIN + '/slangc', f, '-target', tgt, '-entry', 'computeMain', '-stage', 'compute',
                                  '-o', f + '.out'] + opts.split(), timeout=SHRINK_LIMIT)
            for fpath in glob.glob(os.path.join(wd, nm + '.*')):
                os.remove(fpath)
            return rc != 'timeout' and (rc < 0 or rc >= 128)
        if runner.startswith('spirv-slow:'):
            # predicate `spirv-slow:FORM:SECS`: plain `slangc -target spirv` on the FORM file
            # (comp or compc) takes at least SECS seconds; a timeout also counts as slow.
            _, form, secs = runner.split(':')
            f = os.path.join(wd, nm + '.' + form + '.slang')
            rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'spirv', '-entry', 'computeMain', '-stage',
                                  'compute', '-o', f + '.spv'], timeout=SHRINK_LIMIT)
            for fpath in glob.glob(os.path.join(wd, nm + '.*')):
                os.remove(fpath)
            return rc == 'timeout' or t >= float(secs)
        res = one_runner(wd, nm, runner)
        v, det = classify(wd, nm, runner, res, exp)
        for fpath in glob.glob(os.path.join(wd, nm + '.*')):
            os.remove(fpath)
        if pattern:
            return v in ('error', 'blocked') and re.search(pattern, det) is not None
        return v == 'disagree'

    if not interesting(prog):
        print('not reproducible with runner', runner)
        return None
    improved = True
    while improved and tries[0] < max_tries:
        improved = False
        for cand in candidates(prog):
            if tries[0] >= max_tries:
                break
            if size(cand) >= size(prog):
                continue
            if interesting(cand):
                prog = cand
                improved = True
                print('  shrunk to %d bytes (try %d)' % (size(prog), tries[0]), flush=True)
                write_forms(prog, outdir, os.path.basename(base) + '.partial')
                break
    exp = write_forms(prog, outdir, os.path.basename(base))
    print('wrote', base + '.*', 'expected', exp)
    return prog


def one_runner(d, name, runner, extra=''):
    if runner in LOCAL_RUNNERS:
        return LOCAL_RUNNERS[runner](d, name)
    pre, tg = runner.split('-')
    form = 'comp' if pre == 'st' else 'compc'
    meta = json.load(open(os.path.join(d, name + '.json')))
    src = em_compute(meta['prog'], meta['expected'], const=(form == 'compc'), targets=(tg,))
    if extra:
        src = src.replace('-output-using-type', '-output-using-type ' + extra, 1)
    sub = 'shrink_%d' % os.getpid()
    td = os.path.join(TESTDIR, sub)
    os.makedirs(td, exist_ok=True)
    f = os.path.join(td, name + '.slang')
    open(f, 'w').write(src)
    rel = os.path.relpath(f, REPO)
    if tg == 'vk' and not spirv_screen(d, name, form):
        shutil.rmtree(td)
        return timeout_res('slangc -target spirv (prescreen)', COMPILE_LIMIT)
    rc, out, err, t = sh([BIN + '/slang-test', '-server-count', '1', rel], timeout=ST_LIMIT, cwd=REPO)
    if rc == 'timeout':
        shutil.rmtree(td)
        return timeout_res('slang-test ' + tg, ST_LIMIT)
    log = out + err
    act = f + '.%s.actual.txt' % tg
    if re.search(r'^passed test', log, re.M):
        res = {'status': 'ok', 'out': 'expected'}
    elif os.path.exists(act):
        res = actual_result(act)
    else:
        res = {'status': 'error', 'msg': st_error(log, tg)}
    if res.get('status') == 'error' and res.get('msg', '').startswith(('no result', '')) and os.path.exists(act):
        res['msg'] = st_error(open(act, errors='replace').read() + log, tg)
    shutil.rmtree(td)
    return res


# ============================================================== main

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sp = ap.add_subparsers(dest='cmd')
    g = sp.add_parser('gen')
    g.add_argument('--seed', type=int, required=True)
    g.add_argument('--count', type=int, default=50)
    g.add_argument('--out', required=True)
    g.add_argument('--profile', default='mix')
    g.add_argument('--size', default='large', choices=['large', 'small'])
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=5)
    r.add_argument('--runners', default='lean,leanc,slangi,exe,metal,hlsl,glsl,spirv,wgsl,cuda,st')
    r.add_argument('--no-slang-test', action='store_true')
    r.add_argument('--redo', default='', help='comma-separated runners whose stored results are discarded first')
    rp = sp.add_parser('report')
    rp.add_argument('dirs', nargs='+')
    s = sp.add_parser('shrink')
    s.add_argument('path', help='DIR/NAME (without extension)')
    s.add_argument('--runner', required=True)
    s.add_argument('--max-tries', type=int, default=400)
    s.add_argument('--pattern', help='shrink an error whose message matches this regex instead of a value difference')
    o = sp.add_parser('one')
    o.add_argument('path', help='DIR/NAME (without extension)')
    o.add_argument('--runner', required=True)
    a = ap.parse_args()
    if a.cmd == 'gen':
        os.makedirs(a.out, exist_ok=True)
        made = 0
        idx = 0
        while made < a.count:
            prog = gen_program(a.seed, idx, a.profile, a.size)
            idx += 1
            try:
                exp, steps = evaluate(prog)
            except TooLong:
                continue
            write_forms(prog, a.out, 'p%03d' % made)
            made += 1
        print('generated', made, 'programs in', a.out, '(%d candidates)' % idx)
    elif a.cmd == 'run':
        runners = a.runners.split(',')
        if 'st' in runners:
            runners = [x for x in runners if x != 'st'] + ['st-' + t for t in ST_TARGETS] + ['stc-' + t for t in ST_TARGETS]
        run_dir(a.dir, runners, a.jobs, not a.no_slang_test, [x for x in a.redo.split(',') if x])
        report([a.dir])
    elif a.cmd == 'report':
        report(a.dirs)
    elif a.cmd == 'shrink':
        shrink(a.path, a.runner, a.max_tries, a.pattern)
    elif a.cmd == 'one':
        d, n = os.path.dirname(a.path), os.path.basename(a.path)
        meta = json.load(open(a.path + '.json'))
        res = one_runner(d, n, a.runner)
        print(json.dumps(res))
        print(classify(d, n, a.runner, res, meta['expected']))
    else:
        ap.print_help()


if __name__ == '__main__':
    main()

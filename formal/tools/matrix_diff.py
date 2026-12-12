#!/usr/bin/env python3
"""Differential testing of Slang vector and matrix values against the Lean model.

Generates seeded programs over scalars, vectors of 1 to 4 components and matrices of
2..4 by 2..4 (profile `std`; profile `one` adds 1-row and 1-column matrices, which only
D3D targets accept, `slang-ir-validate.cpp:727-741`), with element types float (small
integer values, so every result is exact), int, uint and bool.  Each program is written
twice: as Slang source and as a statement list for `matrix-oracle`
(`formal/Slang/Matrix/Eval.lean`), which evaluates it with the typed model of
`formal/Slang/Matrix/Model.lean`.  The model's numbers are the reference.

Programs avoid undefined behaviour by construction or are discarded by the oracle
(`ub ...`): indices are in range, signed results stay in 32 bits, float results stay
exact integers below 2^24, no division by zero, `%` only on non-negative operands
(F41), no unary minus or `!` on a matrix (F55), printf only through a [noinline] helper
(F53), bool values printed as `b ? 1 : 0` (F22).

Forms of each program NAME (written by `gen`):
  NAME.main.slang  / NAME.mainc.slang   `void main()`, inputs from a [noinline] function
                                        or literal                       -> slangi
  NAME.exe.slang   / NAME.exec.slang    `export __extern_cpp int main()` -> slangc -target exe
  NAME.comp.slang  / NAME.compc.slang   compute shader, inputs from a buffer or literal
                                        -> slang-test cpu/llvm/vk, Metal (tools/mtlrun.m),
                                           compile-only hlsl (+dxc), glsl (+glslang),
                                           spirv (validated), wgsl
Every runner except slangi (which takes no options) runs each form under
-matrix-layout-row-major and -matrix-layout-column-major; values must not change.

Subcommands
  gen     --seed S --count N --out DIR [--profile std|one]
  run     DIR [--jobs 4] [--runners LIST]
  report  DIR [DIR...]
  shrink  DIR NAME RUNNER     smallest program on which RUNNER still disagrees
  one     FILE.slang RUNNER   run one hand-written form through one runner
  layout  --out DIR           matrices in constant and structured buffers (layout check)

Runner names: slangi, slangic, exe-row, exe-col, exec-row, exec-col,
  st-{cpu,llvm,vk}-{row,col}, stc-{cpu,llvm,vk}-{row,col}, metal-row, metal-col,
  metalc-row, metalc-col, hlsl-row, hlsl-col, glsl-row, glsl-col, spirv-row, spirv-col,
  wgsl-row, wgsl-col.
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
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'matrix')
ORACLE = REPO + '/formal/.lake/build/bin/matrix-oracle'
MTLRUN = SCRATCH + '/bin/mtlrun'
TESTDIR = REPO + '/tests/lean-verify-matrix'
ENV = dict(os.environ, DYLD_LIBRARY_PATH=LIB)
LAYOUTS = {'row': '-matrix-layout-row-major', 'col': '-matrix-layout-column-major'}
ST_LAYOUTS = {k: '-xslang ' + v for k, v in LAYOUTS.items()}     # render-test forwards -xslang options
ST_TARGETS = ('cpu', 'llvm', 'vk')

TYN = {'f': 'float', 'i': 'int', 'u': 'uint', 'b': 'bool'}


# ---------------------------------------------------------------- types and shapes

def tname(ty, sh):
    b = TYN[ty]
    if sh[0] == 's':
        return b
    if sh[0] == 'v':
        return '%s%d' % (b, sh[1])
    return '%s%dx%d' % (b, sh[1], sh[2])


def size(sh):
    return 1 if sh[0] == 's' else sh[1] if sh[0] == 'v' else sh[1] * sh[2]


def sx_shape(sh):
    return 's' if sh[0] == 's' else '(v %d)' % sh[1] if sh[0] == 'v' else '(m %d %d)' % (sh[1], sh[2])


# ---------------------------------------------------------------- the generator

class Gen:
    def __init__(self, rng, profile, avoid=()):
        self.rng = rng
        self.profile = profile
        self.avoid = set(avoid)     # 'intmul': no mul() on int/uint/bool; 'booltrans': no bool transpose
        self.vars = {}          # name -> {'ty','sh','storage'}
        self.nvar = 0

    def dims(self):
        lo = 1 if self.profile == 'one' else 2
        return self.rng.randint(lo, 4)

    def rand_ty(self, numeric=False):
        r = self.rng.random()
        if numeric:
            return 'f' if r < 0.5 else 'i' if r < 0.8 else 'u'
        return 'f' if r < 0.4 else 'i' if r < 0.65 else 'u' if r < 0.8 else 'b'

    def rand_sh(self):
        r = self.rng.random()
        if r < 0.15:
            return ['s']
        if r < 0.45:
            return ['v', self.rng.randint(1, 4)]
        return ['m', self.dims(), self.dims()]

    def lit(self, ty, sh):
        n = size(sh)
        if ty == 'b':
            vals = [self.rng.randint(0, 1) for _ in range(n)]
        elif ty == 'u':
            vals = [self.rng.randint(0, 5) for _ in range(n)]
        else:
            vals = [self.rng.randint(-3, 3) for _ in range(n)]
        return ['lit', ty, sh, vals]

    def vars_of(self, ty, sh):
        return [n for n, v in self.vars.items() if v['ty'] == ty and v['sh'] == sh]

    def idx(self, n):
        return self.rng.randrange(n)

    def rt(self):
        return self.rng.random() < 0.4

    def expr(self, ty, sh, d):
        """An expression of element type `ty` and shape `sh`, depth at most `d`."""
        rng = self.rng
        opts = [('lit', 3)]
        vs = self.vars_of(ty, sh)
        if vs:
            opts.append(('var', 6))
        if d > 0:
            opts.append(('id', 0.5))
            if ty != 'b' or True:
                opts.append(('conv', 0.7))
            if sh[0] == 's':
                opts += [('idx', 1.5), ('elem', 2), ('swz', 1), ('mswz', 1)]
                if ty in 'fi':
                    opts.append(('det', 1.5))
                if ty in 'fiu':
                    opts += [('dot', 1.5), ('bin', 1)]
                if ty == 'b':
                    opts += [('any', 1), ('all', 1), ('cmp', 1)]
            elif sh[0] == 'v':
                n = sh[1]
                opts += [('ctor', 2), ('splat', 0.7)]
                if ty in 'fiu' and (n >= 2 or self.profile == 'one'):
                    opts += [('mulMV', 2), ('mulVM', 2)]
                if n >= 2 or self.profile == 'one':
                    opts.append(('row', 2))     # `vector<T,1>` rows need 1-column matrices
                if n >= 2:
                    # a one-component swizzle is a scalar, not a `vector<T,1>`
                    opts += [('ctor_mixed', 1.5), ('swz', 2), ('mswz', 1)]
                if ty in 'fiu':
                    opts.append(('bin', 2))
                if ty in 'fi':
                    opts.append(('neg', 0.5))
                if ty == 'b':
                    opts += [('cmp', 2), ('not', 0.5)]
                    if n >= 2:
                        opts += [('mulMV', 0.3), ('mulVM', 0.3)]
                if n == 4:
                    opts.append(('from22', 1))
            else:
                r, c = sh[1], sh[2]
                opts += [('ctor', 2), ('ctor_rows', 2), ('splat', 0.7), ('transpose', 1.5), ('trunc', 1)]
                if r >= 3:
                    opts.append(('ctor_ext', 1))
                if ty in 'fiu':
                    opts += [('mul', 3), ('bin', 2)]
                if ty == 'b':
                    opts += [('cmp', 2), ('mul', 0.5)]
                if (r, c) == (2, 2):
                    opts.append(('from4', 1))
        if 'intmul' in self.avoid and ty != 'f':
            opts = [o for o in opts if o[0] not in ('mul', 'mulMV', 'mulVM')]
        if 'booltrans' in self.avoid and ty == 'b':
            opts = [o for o in opts if o[0] != 'transpose']
        k = rng.choices([o for o, _ in opts], [w for _, w in opts])[0]
        e = d - 1
        if k == 'lit':
            return self.lit(ty, sh)
        if k == 'var':
            return ['var', rng.choice(vs)]
        if k == 'id':
            return ['id', self.expr(ty, sh, e)]
        if k == 'conv':
            src = rng.choice([t for t in 'fiub' if t != ty])
            return ['conv', ty, self.expr(src, sh, e)]
        if k == 'idx':
            n = rng.randint(1, 4)
            return ['idx', self.expr(ty, ['v', n], e), self.idx(n), self.rt()]
        if k == 'elem':
            r, c = self.dims(), self.dims()
            return ['idx', ['row', self.expr(ty, ['m', r, c], e), self.idx(r), self.rt()], self.idx(c), self.rt()]
        if k == 'swz':
            base = rng.choice([['s']] + [['v', n] for n in range(1, 5)])
            nb = size(base)
            k2 = 1 if sh[0] == 's' else sh[1]
            return ['swz', self.expr(ty, base, e), [self.idx(nb) for _ in range(k2)], rng.choice(['xyzw', 'rgba'])]
        if k == 'mswz':
            r, c = self.dims(), self.dims()
            k2 = 1 if sh[0] == 's' else sh[1]
            return ['mswz', self.expr(ty, ['m', r, c], e), [[self.idx(r), self.idx(c)] for _ in range(k2)],
                    rng.choice(['m', '1'])]
        if k == 'det':
            n = rng.randint(2, 4) if self.profile == 'std' else rng.randint(1, 4)
            return ['det', self.expr(ty, ['m', n, n], e)]
        if k == 'dot':
            n = rng.randint(1, 4)
            return ['dot', self.expr(ty, ['v', n], e), self.expr(ty, ['v', n], e)]
        if k in ('any', 'all'):
            return [k, self.expr(self.rand_ty(), self.rand_sh(), e)]
        if k == 'bin':
            ops = ['add', 'sub', 'mul'] + (['div', 'mod'] if ty in 'iu' else [])
            op = rng.choice(ops)
            if op in ('div', 'mod'):
                # divisor: a positive literal, so the program is usually defined
                rhs = ['lit', ty, ['s'], [rng.randint(1, 3)]] if rng.random() < 0.5 or sh[0] == 's' else \
                    ['lit', ty, sh, [rng.randint(1, 3) for _ in range(size(sh))]]
                return ['bin', op, self.expr(ty, sh, e), rhs]
            if sh[0] != 's' and rng.random() < 0.3:
                if rng.random() < 0.5:
                    return ['bin', op, self.expr(ty, ['s'], e), self.expr(ty, sh, e)]
                return ['bin', op, self.expr(ty, sh, e), self.expr(ty, ['s'], e)]
            return ['bin', op, self.expr(ty, sh, e), self.expr(ty, sh, e)]
        if k == 'cmp':
            st = self.rand_ty(numeric=True)
            return ['cmp', rng.choice(['lt', 'le', 'gt', 'ge', 'eq', 'ne']), self.expr(st, sh, e), self.expr(st, sh, e)]
        if k == 'neg':
            return ['neg', self.expr(ty, sh, e)]
        if k == 'not':
            return ['not', self.expr(ty, sh, e)]
        if k == 'ctor':
            return ['ctor', ty, sh, [self.expr(ty, ['s'], e) for _ in range(size(sh))]]
        if k == 'splat':
            return ['ctor', ty, sh, [self.expr(ty, ['s'], e)]] if rng.random() < 0.5 else \
                ['cast', ty, sh, self.expr(ty, ['s'], e)]
        if k == 'ctor_mixed':
            n = sh[1]
            parts = []
            left = n
            while left > 0:
                p = rng.randint(1, left if len(parts) or left < n else left - 1)
                parts.append(p)
                left -= p
            return ['ctor', ty, sh, [self.expr(ty, ['s'] if p == 1 else ['v', p], e) for p in parts]]
        if k == 'row':
            r = self.dims()
            return ['row', self.expr(ty, ['m', r, sh[1]], e), self.idx(r), self.rt()]
        if k == 'mulMV':
            kk = self.dims()
            return ['mul', self.expr(ty, ['m', sh[1], kk], e), self.expr(ty, ['v', kk], e)]
        if k == 'mulVM':
            kk = self.dims()
            return ['mul', self.expr(ty, ['v', kk], e), self.expr(ty, ['m', kk, sh[1]], e)]
        if k == 'from22':
            return ['cast', ty, sh, self.expr(ty, ['m', 2, 2], e)] if rng.random() < 0.5 else \
                ['ctor', ty, sh, [self.expr(ty, ['m', 2, 2], e)]]
        if k == 'from4':
            return ['cast', ty, sh, self.expr(ty, ['v', 4], e)] if rng.random() < 0.5 else \
                ['ctor', ty, sh, [self.expr(ty, ['v', 4], e)]]
        if k == 'ctor_rows':
            return ['ctor', ty, sh, [self.expr(ty, ['v', sh[2]], e) for _ in range(sh[1])]]
        if k == 'ctor_ext':
            return ['ctor', ty, sh, [self.expr(ty, ['m', sh[1] - 1, sh[2]], e), self.expr(ty, ['v', sh[2]], e)]]
        if k == 'transpose':
            return ['transpose', self.expr(ty, ['m', sh[2], sh[1]], e)]
        if k == 'trunc':
            r2, c2 = rng.randint(sh[1], 4), rng.randint(sh[2], 4)
            if (r2, c2) == (sh[1], sh[2]):
                if r2 < 4:
                    r2 += 1
                elif c2 < 4:
                    c2 += 1
                else:
                    return self.lit(ty, sh)
            return ['cast', ty, sh, self.expr(ty, ['m', r2, c2], e)]
        if k == 'mul':
            kk = self.dims()
            return ['mul', self.expr(ty, ['m', sh[1], kk], e), self.expr(ty, ['m', kk, sh[2]], e)]
        raise Exception(k)

    def place(self):
        """A writable place: (node, ty, shape)."""
        rng = self.rng
        name = rng.choice(list(self.vars))
        v = self.vars[name]
        node, ty, sh = ['var', name], v['ty'], v['sh']
        r = rng.random()
        if sh[0] == 'm':
            if r < 0.3:
                return node, ty, sh
            row = ['row', node, self.idx(sh[1]), self.rt()]
            if r < 0.5:
                return row, ty, ['v', sh[2]]
            if r < 0.7:
                return ['idx', row, self.idx(sh[2]), self.rt()], ty, ['s']
            if r < 0.85:
                k = rng.randint(1, min(4, sh[2]))
                ids = rng.sample(range(sh[2]), k)
                return ['swz', row, ids, rng.choice(['xyzw', 'rgba'])], ty, ['s'] if k == 1 else ['v', k]
            cells = [[i, j] for i in range(sh[1]) for j in range(sh[2])]
            k = rng.randint(1, 4)
            pick = rng.sample(cells, k)
            return ['mswz', node, pick, rng.choice(['m', '1'])], ty, ['s'] if k == 1 else ['v', k]
        if sh[0] == 'v':
            if r < 0.35:
                return node, ty, sh
            if r < 0.65:
                return ['idx', node, self.idx(sh[1]), self.rt()], ty, ['s']
            k = rng.randint(1, sh[1])
            ids = rng.sample(range(sh[1]), k)
            return ['swz', node, ids, rng.choice(['xyzw', 'rgba'])], ty, ['s'] if k == 1 else ['v', k]
        return node, ty, sh

    def program(self, nstmt):
        rng = self.rng
        stmts = []
        for _ in range(rng.randint(1, 2)):
            stmts.append(self.let_stmt())
        while len(stmts) < nstmt:
            r = rng.random()
            if r < 0.25:
                stmts.append(self.let_stmt())
            elif r < 0.5:
                p, ty, sh = self.place()
                if sh[0] != 's' and rng.random() < 0.15:
                    stmts.append(['set', p, self.expr(ty, ['s'], 2), 'assign'])     # splat: `v = 42`
                else:
                    stmts.append(['set', p, self.expr(ty, sh, 2), 'assign'])
            elif r < 0.7:
                p, ty, sh = self.place()
                if ty == 'b':
                    continue
                op = rng.choice(['add', 'sub', 'mul'] + (['div', 'mod'] if ty in 'iu' else []))
                via = 'inout' if p[0] in ('row', 'idx') and op in ('add', 'sub', 'mul') and rng.random() < 0.4 else 'op'
                if op in ('div', 'mod'):
                    rhs = ['lit', ty, ['s'], [rng.randint(1, 3)]]
                elif sh[0] != 's' and rng.random() < 0.3 and via == 'op':
                    rhs = self.expr(ty, ['s'], 1)
                else:
                    rhs = self.expr(ty, sh, 2)
                stmts.append(['op', op, p, rhs, via])
            else:
                ty, sh = self.rand_ty(), self.rand_sh()
                stmts.append(['print', self.expr(ty, sh, rng.choice([1, 2, 2, 3]))])
        for n in list(self.vars):
            stmts.append(['print', ['var', n]])
        return stmts

    def let_stmt(self):
        rng = self.rng
        ty, sh = self.rand_ty(), self.rand_sh()
        name = 'x%d' % self.nvar
        self.nvar += 1
        e = self.expr(ty, sh, rng.choice([1, 2, 2, 3]))
        style = 'expr'
        if sh[0] != 's' and rng.random() < 0.15:
            e = ['ctor', ty, sh, [self.expr(ty, ['s'], 1) for _ in range(size(sh))]]
            style = 'list'            # `T x = { a, b, ... };`
        elif sh[0] != 's' and rng.random() < 0.1:
            e = self.expr(ty, ['s'], 1)
            style = 'scalar'          # `T x = s;` (implicit splat)
        storage = rng.choice(['local', 'local', 'field', 'array'])
        self.vars[name] = {'ty': ty, 'sh': sh, 'storage': storage}
        return ['let', name, ty, sh, e, style]


# ---------------------------------------------------------------- S-expressions for the oracle

def to_sx(e):
    k = e[0]
    if k == 'lit':
        return '(lit %s %s %s)' % (e[1], sx_shape(e[2]), ' '.join(str(v) for v in e[3]))
    if k == 'var':
        return e[1]
    if k == 'id':
        return '(id %s)' % to_sx(e[1])
    if k == 'conv':
        return '(conv %s %s)' % (e[1], to_sx(e[2]))
    if k in ('row', 'idx'):
        return '(%s %s %d)' % (k, to_sx(e[1]), e[2])
    if k == 'swz':
        return '(swz %s %s)' % (to_sx(e[1]), ' '.join(str(i) for i in e[2]))
    if k == 'mswz':
        return '(mswz %s %s)' % (to_sx(e[1]), ' '.join('%d %d' % (i, j) for i, j in e[2]))
    if k in ('det', 'transpose', 'any', 'all', 'neg', 'not'):
        return '(%s %s)' % (k, to_sx(e[1]))
    if k in ('dot', 'mul'):
        return '(%s %s %s)' % (k, to_sx(e[1]), to_sx(e[2]))
    if k in ('bin', 'cmp'):
        return '(%s %s %s %s)' % (k, e[1], to_sx(e[2]), to_sx(e[3]))
    if k == 'ctor':
        return '(ctor %s %s %s)' % (e[1], sx_shape(e[2]), ' '.join(to_sx(a) for a in e[3]))
    if k == 'cast':
        return '(cast %s %s %s)' % (e[1], sx_shape(e[2]), to_sx(e[3]))
    raise Exception(k)


def prog_sx(stmts):
    out = []
    for s in stmts:
        if s[0] == 'let':
            out.append('(let %s %s %s %s)' % (s[1], s[2], sx_shape(s[3]), to_sx(s[4])))
        elif s[0] == 'set':
            out.append('(set %s %s)' % (to_sx(s[1]), to_sx(s[2])))
        elif s[0] == 'op':
            out.append('(op %s %s %s)' % (s[1], to_sx(s[2]), to_sx(s[3])))
        else:
            out.append('(print %s)' % to_sx(s[1]))
    return '\n'.join(out)


def run_oracle(progs, work):
    """progs: {name: stmts}.  Returns {name: ('ok', [ints]) | ('ub'|'err', msg)}."""
    path = os.path.join(work, 'oracle-in.txt')
    with open(path, 'w') as fh:
        for n, st in progs.items():
            fh.write('#prog %s\n%s\n' % (n, prog_sx(st)))
    p = subprocess.run([ORACLE, path], capture_output=True, text=True, timeout=600)
    res = {}
    cur = None
    for line in p.stdout.splitlines():
        if line.startswith('#prog '):
            cur = line[6:].strip()
        elif cur is not None:
            if line.startswith('ok'):
                res[cur] = ('ok', [int(x) for x in line[2:].split()])
            elif line.startswith('ub '):
                res[cur] = ('ub', line[3:])
            else:
                res[cur] = ('err', line)
    return res


# ---------------------------------------------------------------- Slang source

SWZ = {'xyzw': 'xyzw', 'rgba': 'rgba'}
BINOP = {'add': '+', 'sub': '-', 'mul': '*', 'div': '/', 'mod': '%'}
CMPOP = {'lt': '<', 'le': '<=', 'gt': '>', 'ge': '>=', 'eq': '==', 'ne': '!='}


class Render:
    def __init__(self, prog, runtime):
        self.prog = prog
        self.runtime = runtime
        self.inputs = []      # runtime input words
        self.inout_types = set()

    def inp(self, v):
        self.inputs.append(int(v))
        return 'inp(%d)' % (len(self.inputs) - 1)

    def scalar_lit(self, ty, v):
        if self.runtime:
            x = self.inp(v)
            return {'f': 'float(%s)' % x, 'i': x, 'u': 'uint(%s)' % x, 'b': '(%s != 0)' % x}[ty]
        if ty == 'f':
            return '%d.0' % v if v >= 0 else '(%d.0)' % v
        if ty == 'i':
            return '%d' % v if v >= 0 else '(%d)' % v
        if ty == 'u':
            return '%du' % v
        return 'true' if v else 'false'

    def index(self, i, rt):
        return self.inp(i) if (rt and self.runtime) else str(i)

    def var(self, name):
        v = self.prog['vars'][name]
        if v['storage'] == 'field':
            return 'st.%s' % name
        if v['storage'] == 'array':
            return '%s[%s]' % (name, self.index(1, True))
        return name

    def e(self, n):
        k = n[0]
        if k == 'lit':
            ty, sh, vals = n[1], n[2], n[3]
            parts = [self.scalar_lit(ty, v) for v in vals]
            if sh[0] == 's':
                return parts[0]
            return '%s(%s)' % (tname(ty, sh), ', '.join(parts))
        if k == 'var':
            return self.var(n[1])
        if k == 'id':
            return 'idf(%s)' % self.e(n[1])
        if k == 'conv':
            return '((%s)(%s))' % (tname(n[1], self.shape_of(n[2])), self.e(n[2]))
        if k == 'row':
            return '(%s)[%s]' % (self.e(n[1]), self.index(n[2], n[3]))
        if k == 'idx':
            return '(%s)[%s]' % (self.e(n[1]), self.index(n[2], n[3]))
        if k == 'swz':
            return '(%s).%s' % (self.e(n[1]), ''.join(SWZ[n[3]][i] for i in n[2]))
        if k == 'mswz':
            if n[3] == 'm':
                s = ''.join('_m%d%d' % (i, j) for i, j in n[2])
            else:
                s = ''.join('_%d%d' % (i + 1, j + 1) for i, j in n[2])
            return '(%s).%s' % (self.e(n[1]), s)
        if k in ('det', 'transpose', 'any', 'all'):
            return '%s(%s)' % ({'det': 'determinant'}.get(k, k), self.e(n[1]))
        if k == 'neg':
            return '(-(%s))' % self.e(n[1])
        if k == 'not':
            return '(!(%s))' % self.e(n[1])
        if k in ('dot', 'mul'):
            return '%s(%s, %s)' % (k, self.e(n[1]), self.e(n[2]))
        if k == 'bin':
            return '(%s %s %s)' % (self.e(n[2]), BINOP[n[1]], self.e(n[3]))
        if k == 'cmp':
            return '(%s %s %s)' % (self.e(n[2]), CMPOP[n[1]], self.e(n[3]))
        if k == 'ctor':
            return '%s(%s)' % (tname(n[1], n[2]), ', '.join(self.e(a) for a in n[3]))
        if k == 'cast':
            return '((%s)(%s))' % (tname(n[1], n[2]), self.e(n[3]))
        raise Exception(k)

    def shape_of(self, n):
        return shape_of(n, self.prog['vars'])

    def put_lines(self, ty, sh, tmp, k0):
        out = []
        conv = {'f': 'pf(%s)', 'i': '%s', 'u': 'int(%s)', 'b': '(%s ? 1 : 0)'}[ty]
        if sh[0] == 's':
            cells = [tmp]
        elif sh[0] == 'v':
            cells = ['%s[%d]' % (tmp, i) for i in range(sh[1])]
        else:
            cells = ['%s[%d][%d]' % (tmp, i, j) for i in range(sh[1]) for j in range(sh[2])]
        for i, c in enumerate(cells):
            out.append('put(%d, %s);' % (k0 + i, conv % c))
        return out

    def body(self):
        lines = []
        k = 0
        vars_ = self.prog['vars']
        for s in self.prog['stmts']:
            if s[0] == 'let':
                name, ty, sh, e, style = s[1], s[2], s[3], s[4], s[5]
                st = vars_[name]['storage']
                if style == 'list' and e[0] != 'ctor':
                    style = 'expr'       # the shrinker replaced the constructor
                if style == 'list':
                    rhs = '{ %s }' % ', '.join(self.e(a) for a in e[3])
                else:
                    rhs = self.e(e)
                if st == 'local':
                    lines.append('%s %s = %s;' % (tname(ty, sh), name, rhs))
                elif st == 'field':
                    if style == 'list':
                        lines.append('{ %s t_ = %s; st.%s = t_; }' % (tname(ty, sh), rhs, name))
                    else:
                        lines.append('st.%s = %s;' % (name, rhs))
                else:
                    lines.append('%s %s[2];' % (tname(ty, sh), name))
                    if style == 'list':
                        lines.append('{ %s t_ = %s; %s = t_; }' % (tname(ty, sh), rhs, self.var(name)))
                    else:
                        lines.append('%s = %s;' % (self.var(name), rhs))
            elif s[0] == 'set':
                lines.append('%s = %s;' % (self.e(s[1]), self.e(s[2])))
            elif s[0] == 'op':
                op, p, rhs, via = s[1], s[2], s[3], s[4]
                if via == 'inout':
                    ty, sh = self.type_of(p), self.shape_of(p)
                    self.inout_types.add((op, ty, tuple(sh)))
                    lines.append('inout_%s(%s, %s);' % (op, self.e(p), self.e(rhs)))
                else:
                    lines.append('%s %s= %s;' % (self.e(p), BINOP[op], self.e(rhs)))
            else:
                e = s[1]
                ty, sh = self.type_of(e), self.shape_of(e)
                lines.append('{')
                lines.append('    %s t_ = %s;' % (tname(ty, sh), self.e(e)))
                for l in self.put_lines(ty, sh, 't_', k):
                    lines.append('    ' + l)
                lines.append('}')
                k += size(sh)
        self.nout = k
        return lines

    def type_of(self, n):
        return type_of(n, self.prog['vars'])

    def prelude(self):
        out = ['T idf<T>(T x) { return x; }',
               'int pf(float x) { int i = int(x); return float(i) == x ? i : 2147483647; }']
        for op, ty, sh in sorted(self.inout_types):
            t = tname(ty, list(sh))
            out.append('void inout_%s(inout %s r, %s k) { r %s= k; }' % (op, t, t, BINOP[op]))
        fields = [(n, v) for n, v in self.prog['vars'].items() if v['storage'] == 'field']
        if fields:
            out.append('struct St { %s };' % ' '.join('%s %s;' % (tname(v['ty'], v['sh']), n) for n, v in fields))
        return out

    def decls(self):
        if any(v['storage'] == 'field' for v in self.prog['vars'].values()):
            return ['St st;']
        return []


def type_of(n, vars_):
    k = n[0]
    if k in ('lit', 'conv', 'ctor', 'cast'):
        return n[1]
    if k == 'var':
        return vars_[n[1]]['ty']
    if k in ('cmp', 'any', 'all', 'not'):
        return 'b'
    if k in ('bin',):
        return type_of(n[2], vars_)
    return type_of(n[1], vars_)


def shape_of(n, vars_):
    k = n[0]
    if k in ('lit',):
        return n[2]
    if k in ('ctor', 'cast'):
        return n[2]
    if k == 'var':
        return vars_[n[1]]['sh']
    if k in ('conv',):
        return shape_of(n[2], vars_)
    if k in ('id', 'neg', 'not'):
        return shape_of(n[1], vars_)
    if k == 'row':
        return ['v', shape_of(n[1], vars_)[2]]
    if k in ('idx', 'det', 'dot', 'any', 'all'):
        return ['s']
    if k == 'swz':
        return ['s'] if len(n[2]) == 1 else ['v', len(n[2])]
    if k == 'mswz':
        return ['s'] if len(n[2]) == 1 else ['v', len(n[2])]
    if k == 'transpose':
        s = shape_of(n[1], vars_)
        return ['m', s[2], s[1]]
    if k == 'mul':
        a, b = shape_of(n[1], vars_), shape_of(n[2], vars_)
        if a[0] == 'm' and b[0] == 'm':
            return ['m', a[1], b[2]]
        if a[0] == 'm':
            return ['v', a[1]]
        return ['v', b[2]]
    if k in ('bin', 'cmp'):
        a, b = shape_of(n[2], vars_), shape_of(n[3], vars_)
        return b if a[0] == 's' else a
    raise Exception(k)


def render(prog, form):
    """form: main, mainc, exe, exec, comp, compc."""
    runtime = form in ('main', 'exe', 'comp')
    r = Render(prog, runtime)
    body = r.body()
    pre = r.prelude()
    out = []
    if form.startswith('comp'):
        nout = max(r.nout, 1)
        out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=inB' % ' '.join(str(v) for v in (r.inputs or [0])))
        out.append('RWStructuredBuffer<int> inB;')
        out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outB' % ' '.join(['0'] * nout))
        out.append('RWStructuredBuffer<int> outB;')
        out.append('int inp(int k) { return inB[k]; }')
        out.append('void put(int k, int v) { outB[k] = v; }')
    else:
        out.append('[noinline] void put(int k, int v) { printf("%d\\n", v); }')
        if runtime:
            words = r.inputs or [0]
            out.append('[noinline] int inp(int k) { int a[%d] = { %s }; return a[k]; }'
                       % (len(words), ', '.join(str(v) for v in words)))
    out += pre
    if form.startswith('comp'):
        out.append('[numthreads(1,1,1)]')
        out.append('void computeMain()')
    elif form.startswith('exe'):
        out.append('export __extern_cpp int main()')
    else:
        out.append('void main()')
    out.append('{')
    for l in r.decls() + body:
        out.append('    ' + l)
    if form.startswith('exe'):
        out.append('    return 0;')
    out.append('}')
    return '\n'.join(out) + '\n', r


def write_forms(d, name, prog, expected):
    with open(os.path.join(d, name + '.json'), 'w') as fh:
        json.dump({'prog': prog, 'expected': expected}, fh)
    for form in ('main', 'mainc', 'exe', 'exec', 'comp', 'compc'):
        src, r = render(prog, form)
        if form.startswith('comp'):
            head = []
            for t in ST_TARGETS:
                for lay in ('row', 'col'):
                    head.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type %s'
                                % (t, ST_LAYOUTS[lay]))
            tail = ['// CHECK: type: int32_t'] + ['// CHECK-NEXT: {{^}}%d{{$}}' % v for v in expected]
            src = '\n'.join(head) + '\n' + src + '\n'.join(tail) + '\n'
        with open(os.path.join(d, '%s.%s.slang' % (name, form)), 'w') as fh:
            fh.write(src)


def cmd_gen(a):
    os.makedirs(a.out, exist_ok=True)
    rng = random.Random(a.seed)
    kept = {}
    tries = 0
    stats = {'ub': 0, 'err': 0}
    while len(kept) < a.count and tries < a.count * 20:
        batch = {}
        for _ in range(max(20, 2 * (a.count - len(kept)))):
            g = Gen(random.Random(rng.random()), a.profile, a.avoid.split(',') if a.avoid else ())
            st = g.program(rng.randint(3, 7))
            nm = 'p%04d' % tries
            tries += 1
            batch[nm] = {'stmts': st, 'vars': g.vars}
        res = run_oracle({n: p['stmts'] for n, p in batch.items()}, a.out)
        for n, p in batch.items():
            r = res.get(n, ('err', 'no oracle result'))
            if r[0] == 'ok' and len(kept) < a.count and len(r[1]) <= 400:
                kept[n] = (p, r[1])
            elif r[0] == 'ub':
                stats['ub'] += 1
            elif r[0] == 'err':
                stats['err'] += 1
                print('oracle err', n, r[1], file=sys.stderr)
    for n, (p, exp) in kept.items():
        write_forms(a.out, n, p, exp)
    with open(os.path.join(a.out, 'gen.json'), 'w') as fh:
        json.dump({'seed': a.seed, 'count': len(kept), 'profile': a.profile, 'avoid': a.avoid, 'tried': tries, **stats}, fh)
    print('kept %d of %d tried (ub %d, err %d)' % (len(kept), tries, stats['ub'], stats['err']))


# ---------------------------------------------------------------- runners

def sh(cmd, timeout=300, env=ENV, cwd=None):
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout, env=env, cwd=cwd)
        return p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace'), time.time() - t0
    except subprocess.TimeoutExpired:
        return 'timeout', '', '', time.time() - t0


def nums(text):
    return [int(x) for x in re.findall(r'^\s*(-?\d+)\s*$', text, re.M)]


def first_error(text):
    for pat in (r'Assertion[^\n]*', r'assert[^\n]*failed[^\n]*', r'error\[E9999\d\][^\n]*', r'internal error[^\n]*',
                r'error\[?[A-Z]?\d*\]?[^\n]*', r'Segmentation[^\n]*', r'[^\n]*VUID[^\n]*', r'error: line[^\n]*',
                r'[^\n]* error :[^\n]*', r'[^\n]*error:[^\n]*', r'[^\n]*invalid[^\n]*'):
        m = re.search(pat, text, re.I)
        if m:
            return m.group(0).strip()[:220]
    return text.strip()[-220:]


def crashy(rc, text):
    return rc in (-11, -6, 134, 139, 'timeout') or re.search(r'E9999\d|internal error|Assertion|SIGSEGV', text) is not None


def run_slangi(d, n, form='main'):
    rc, out, err, t = sh([BIN + '/slangi', os.path.join(d, '%s.%s.slang' % (n, form))], timeout=120)
    if rc != 0 or re.search(r'error\[', out + err):
        return {'status': 'crash' if crashy(rc, out + err) else 'cfail', 'msg': first_error(out + err), 'rc': str(rc)}
    return {'status': 'ok', 'out': nums(out)}


def run_exe(d, n, form, lay):
    src = os.path.join(d, '%s.%s.slang' % (n, form))
    exe = os.path.join(d, 'bin', '%s.%s.%s' % (n, form, lay))
    os.makedirs(os.path.join(d, 'bin'), exist_ok=True)
    rc, out, err, t = sh([BIN + '/slangc', src, '-target', 'exe', LAYOUTS[lay], '-o', exe], timeout=300)
    if rc != 0 or not os.path.exists(exe):
        return {'status': 'crash' if crashy(rc, out + err) else 'cfail', 'msg': first_error(out + err), 'rc': str(rc)}
    rc, out, err, t = sh([exe], timeout=60)
    try:
        os.remove(exe)
        for f in glob.glob(exe + '*'):
            os.remove(f) if os.path.isfile(f) else shutil.rmtree(f)
    except OSError:
        pass
    if rc != 0:
        return {'status': 'runerr', 'msg': 'exit %s %s' % (rc, first_error(err))}
    return {'status': 'ok', 'out': nums(out)}


def mtl_spec(src):
    out = []
    for i, m in enumerate(re.finditer(r'//TEST_INPUT:ubuffer\(data=\[([^\]]*)\][^)]*\)', src)):
        words = m.group(1).split()
        out.append('buf %d %d %s' % (i, len(words), ' '.join(words)))
    return '\n'.join(out) + '\n'


def run_metal(d, n, form, lay):
    src_path = os.path.join(d, '%s.%s.slang' % (n, form))
    src = open(src_path).read()
    td = os.path.join(d, 'mtl')
    os.makedirs(td, exist_ok=True)
    msl = os.path.join(td, '%s.%s.%s.metal' % (n, form, lay))
    rc, out, err, t = sh([BIN + '/slangc', src_path, '-target', 'metal', '-entry', 'computeMain', '-stage', 'compute',
                          LAYOUTS[lay], '-o', msl], timeout=120)
    if rc != 0:
        return {'status': 'crash' if crashy(rc, out + err) else 'cfail', 'msg': first_error(out + err)}
    spec = os.path.join(td, '%s.%s.%s.spec' % (n, form, lay))
    open(spec, 'w').write(mtl_spec(src))
    rc, out, err, t = sh([MTLRUN, msl, 'computeMain', 'safe', spec], timeout=60)
    if rc != 0:
        return {'status': 'runerr', 'msg': first_error(out + err)}
    # mtlrun prints every buffer; the output buffer is the last one bound (`buf 1`, or `buf 0`
    # for the literal form, which also declares inB).
    bufs = re.findall(r'buffer\((\d+)\):([^\n]*)', out)
    if not bufs:
        return {'status': 'runerr', 'msg': 'no buffers printed: ' + out[:100]}
    vals = [int(x) for x in bufs[-1][1].split()]
    return {'status': 'ok', 'out': vals}


def run_compile(d, n, target, lay):
    src = os.path.join(d, '%s.comp.slang' % n)
    td = os.path.join(d, 'cc')
    os.makedirs(td, exist_ok=True)
    ext = {'hlsl': 'hlsl', 'glsl': 'comp', 'spirv': 'spv', 'wgsl': 'wgsl'}[target]
    o = os.path.join(td, '%s.%s.%s' % (n, lay, ext))
    env = dict(ENV, SLANG_RUN_SPIRV_VALIDATION='1') if target == 'spirv' else ENV
    rc, out, err, t = sh([BIN + '/slangc', src, '-target', target, '-entry', 'computeMain', '-stage', 'compute',
                          LAYOUTS[lay], '-o', o], timeout=120, env=env)
    if rc != 0:
        return {'status': 'crash' if crashy(rc, out + err) else 'cfail', 'msg': first_error(out + err), 'rc': str(rc)}
    if target == 'hlsl' and shutil.which('dxc'):
        rc, out, err, t = sh(['dxc', '-T', 'cs_6_2', '-E', 'computeMain', '-enable-16bit-types', o, '-Fo', o + '.dxil'], timeout=120)
        if rc != 0:
            return {'status': 'invalid', 'msg': 'dxc: ' + first_error(out + err)}
    if target == 'glsl' and shutil.which('glslangValidator'):
        rc, out, err, t = sh(['glslangValidator', '--target-env', 'vulkan1.2', '-S', 'comp', o, '-o', o + '.spv'], timeout=120)
        if rc != 0:
            return {'status': 'invalid', 'msg': 'glslang: ' + first_error(out + err)}
    for f in glob.glob(o + '*'):
        os.remove(f)
    return {'status': 'compiled'}


def actual_result(path):
    txt = open(path, errors='replace').read()
    if not txt.startswith('type:'):
        return {'status': 'cfail', 'msg': first_error(txt)}
    return {'status': 'ok', 'out': nums(txt)}


def st_names():
    out = []
    for t in ST_TARGETS:
        for lay in ('row', 'col'):
            out.append((t, lay))
    return out


def run_slang_test(d, names, sub, jobs):
    td = os.path.join(TESTDIR, sub)
    os.makedirs(td, exist_ok=True)
    for n in names:
        for form in ('comp', 'compc'):
            shutil.copy(os.path.join(d, '%s.%s.slang' % (n, form)), os.path.join(td, '%s_%s.slang' % (n, form)))
    rel = os.path.relpath(td, REPO)
    rc, out, err, t = sh([BIN + '/slang-test', '-server-count', str(jobs), rel + '/'], timeout=14400, cwd=REPO)
    log = out + err
    with open(os.path.join(d, 'slang-test.log'), 'w') as fh:
        fh.write(log)
    results = {}
    for n in names:
        for form, pre in (('comp', 'st'), ('compc', 'stc')):
            base = '%s/%s_%s.slang' % (rel, n, form)
            for i, (tg, lay) in enumerate(st_names()):
                tname_ = base if i == 0 else '%s.%d' % (base, i)
                key = '%s-%s-%s' % (pre, tg, lay)
                full = "'%s (%s)'" % (tname_, tg)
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
                m = re.search(re.escape(full) + r'[^\n]*\n((?:[^\n]*\n){0,40})', log)
                results.setdefault(n, {})[key] = {'status': 'cfail', 'msg': first_error(m.group(1)) if m else 'no result'}
    shutil.rmtree(td)
    try:
        os.rmdir(TESTDIR)
    except OSError:
        pass
    return results


def local_runners():
    r = {'slangi': lambda d, n: run_slangi(d, n, 'main'), 'slangic': lambda d, n: run_slangi(d, n, 'mainc')}
    for lay in ('row', 'col'):
        r['exe-' + lay] = (lambda l: lambda d, n: run_exe(d, n, 'exe', l))(lay)
        r['exec-' + lay] = (lambda l: lambda d, n: run_exe(d, n, 'exec', l))(lay)
        r['metal-' + lay] = (lambda l: lambda d, n: run_metal(d, n, 'comp', l))(lay)
        r['metalc-' + lay] = (lambda l: lambda d, n: run_metal(d, n, 'compc', l))(lay)
        for tg in ('hlsl', 'glsl', 'spirv', 'wgsl'):
            r['%s-%s' % (tg, lay)] = (lambda t, l: lambda d, n: run_compile(d, n, t, l))(tg, lay)
    return r


LOCAL = local_runners()
ALL_RUNNERS = list(LOCAL) + ['%s-%s-%s' % (p, t, l) for p in ('st', 'stc') for t, l in st_names()]


def cmd_run(a):
    d = a.dir
    runners = a.runners.split(',') if a.runners else ALL_RUNNERS
    names = sorted(os.path.basename(p)[:-5] for p in glob.glob(os.path.join(d, 'p*.json')))
    rpath = os.path.join(d, 'results.json')
    results = json.load(open(rpath)) if os.path.exists(rpath) else {}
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
            if done % 200 == 0:
                json.dump(results, open(rpath, 'w'))
                print('%d/%d local tasks, %.0fs' % (done, len(tasks), time.time() - t0), flush=True)
    json.dump(results, open(rpath, 'w'))
    if any(r.startswith('st') for r in runners):
        todo = [n for n in names if 'st-cpu-row' not in results.get(n, {})]
        if todo:
            sub = os.path.basename(os.path.abspath(d))
            for n, v in run_slang_test(d, todo, sub, a.jobs).items():
                results.setdefault(n, {}).update(v)
    json.dump(results, open(rpath, 'w'))
    print('run done in %.0fs' % (time.time() - t0))


def classify(res, expected):
    st = res.get('status')
    if st == 'ok':
        if res['out'] == 'expected' or res['out'] == expected:
            return 'agree', ''
        return 'differ', 'values'
    if st == 'compiled':
        return 'compiled', ''
    return st, res.get('msg', '')


def cmd_report(a):
    tot = {}
    sigs = {}
    per_prog = {}
    for d in a.dirs:
        results = json.load(open(os.path.join(d, 'results.json')))
        for n, rr in sorted(results.items()):
            exp = json.load(open(os.path.join(d, n + '.json')))['expected']
            for r, res in rr.items():
                c, msg = classify(res, exp)
                tot.setdefault(r, {}).setdefault(c, 0)
                tot[r][c] += 1
                if c not in ('agree', 'compiled'):
                    key = (r.split('-')[0] if not r.startswith('st') else r.rsplit('-', 1)[0], c,
                           re.sub(r'\d+', 'N', msg)[:120])
                    sigs.setdefault(key, []).append('%s/%s:%s' % (os.path.basename(d), n, r))
    print('== totals per runner')
    for r in sorted(tot):
        print('%-16s %s' % (r, ' '.join('%s=%d' % kv for kv in sorted(tot[r].items()))))
    print('== disagreement signatures')
    for k, v in sorted(sigs.items(), key=lambda kv: -len(kv[1])):
        print('%5d  %-10s %-8s %s' % (len(v), k[0], k[1], k[2]))
        print('       e.g. %s' % ', '.join(v[:4]))


# ---------------------------------------------------------------- shrinking

def subexpr_paths(node, path=()):
    """Paths to every expression node inside a statement-level expression."""
    yield path
    k = node[0]
    if k in ('lit', 'var'):
        return
    if k in ('id', 'det', 'transpose', 'any', 'all', 'neg', 'not'):
        kids = [1]
    elif k == 'conv':
        kids = [2]
    elif k in ('row', 'idx', 'swz', 'mswz'):
        kids = [1]
    elif k in ('dot', 'mul'):
        kids = [1, 2]
    elif k in ('bin', 'cmp'):
        kids = [2, 3]
    elif k == 'ctor':
        for i in range(len(node[3])):
            yield from subexpr_paths(node[3][i], path + (3, i))
        return
    elif k == 'cast':
        kids = [3]
    else:
        kids = []
    for i in kids:
        yield from subexpr_paths(node[i], path + (i,))


def get_at(node, path):
    for p in path:
        node = node[p]
    return node


def set_at(node, path, val):
    node = copy.deepcopy(node)
    if not path:
        return val
    cur = node
    for p in path[:-1]:
        cur = cur[p]
    cur[path[-1]] = val
    return node


def expr_slot(stmt):
    return {'let': 4, 'set': 2, 'op': 3, 'print': 1}[stmt[0]]


def candidates(prog):
    stmts = prog['stmts']
    vars_ = prog['vars']
    # drop a statement
    for i in range(len(stmts)):
        yield dict(prog, stmts=stmts[:i] + stmts[i + 1:])
    # replace an expression by a same-typed child, or by a literal of zeros/ones
    for i, s in enumerate(stmts):
        slot = expr_slot(s)
        root = s[slot]
        for path in list(subexpr_paths(root)):
            node = get_at(root, path)
            if node[0] == 'lit':
                if any(v not in (0, 1) for v in node[3]):
                    yield dict(prog, stmts=stmts[:i] + [set_at(s, (slot,) + path, ['lit', node[1], node[2], [1 if v else 0 for v in node[3]]])] + stmts[i + 1:])
                continue
            try:
                ty, shp = type_of(node, vars_), shape_of(node, vars_)
            except Exception:
                continue
            for cp in subexpr_paths(node):
                if not cp:
                    continue
                child = get_at(node, cp)
                try:
                    if type_of(child, vars_) == ty and shape_of(child, vars_) == shp:
                        yield dict(prog, stmts=stmts[:i] + [set_at(s, (slot,) + path, child)] + stmts[i + 1:])
                except Exception:
                    pass
            if node[0] != 'var':
                yield dict(prog, stmts=stmts[:i] + [set_at(s, (slot,) + path, ['lit', ty, shp, [1] * size(shp)])] + stmts[i + 1:])
    # simplify storage
    for n, v in vars_.items():
        if v['storage'] != 'local':
            nv = copy.deepcopy(vars_)
            nv[n]['storage'] = 'local'
            yield dict(prog, vars=nv)
    # constant indices
    for i, s in enumerate(stmts):
        txt = json.dumps(s)
        if 'true]' in txt:
            yield dict(prog, stmts=stmts[:i] + [json.loads(txt.replace('true]', 'false]'))] + stmts[i + 1:])


def used_vars(prog):
    txt = json.dumps(prog['stmts'])
    return {n: v for n, v in prog['vars'].items() if '"%s"' % n in txt}


def one_check(prog, runner, work, sig):
    """Does `runner` still disagree with the oracle on `prog` in the same way?"""
    prog = dict(prog, vars=used_vars(prog))
    res = run_oracle({'q': prog['stmts']}, work).get('q')
    if not res or res[0] != 'ok':
        return False
    exp = res[1]
    for f in glob.glob(os.path.join(work, 'q.*')):
        os.remove(f)
    write_forms(work, 'q', prog, exp)
    out = run_named(work, 'q', runner)
    c, msg = classify(out, exp)
    if sig[0] == 'differ':
        return c == 'differ'
    return c == sig[0] and re.sub(r'\d+', 'N', msg)[:60] == re.sub(r'\d+', 'N', sig[1])[:60]


def run_named(d, n, runner, extra=''):
    if runner in LOCAL:
        return LOCAL[runner](d, n)
    pre, tg, lay = runner.split('-')[:3]
    form = 'comp' if pre == 'st' else 'compc'
    src = open(os.path.join(d, '%s.%s.slang' % (n, form))).read()
    src = re.sub(r'^//TEST:.*\n', '', src, flags=re.M)
    src = '//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type %s %s\n' % (tg, ST_LAYOUTS[lay], extra) + src
    td = os.path.join(TESTDIR, 'shrink')
    os.makedirs(td, exist_ok=True)
    f = os.path.join(td, 'q.slang')
    open(f, 'w').write(src)
    rc, out, err, t = sh([BIN + '/slang-test', '-server-count', '1', os.path.relpath(f, REPO)], timeout=600, cwd=REPO)
    log = out + err
    act = f + '.%s.actual.txt' % tg
    if re.search(r'^passed test', log, re.M):
        res = {'status': 'ok', 'out': 'expected'}
    elif os.path.exists(act):
        res = actual_result(act)
    else:
        res = {'status': 'cfail', 'msg': first_error(log)}
    shutil.rmtree(td)
    try:
        os.rmdir(TESTDIR)
    except OSError:
        pass
    return res


def cmd_shrink(a):
    meta = json.load(open(os.path.join(a.dir, a.name + '.json')))
    prog = meta['prog']
    work = os.path.join(a.dir, 'shrink-%s-%s' % (a.name, a.runner))
    os.makedirs(work, exist_ok=True)
    first = run_named(a.dir, a.name, a.runner)
    c, msg = classify(first, meta['expected'])
    if c in ('agree', 'compiled'):
        print('runner agrees; nothing to shrink')
        return
    sig = (c, msg)
    print('signature:', sig)
    changed = True
    tries = 0
    while changed and tries < a.max_tries:
        changed = False
        cur = len(json.dumps(prog['stmts'])) + len(json.dumps(prog['vars']))
        for cand in candidates(prog):
            if len(json.dumps(cand['stmts'])) + len(json.dumps(cand['vars'])) >= cur:
                continue
            tries += 1
            if tries > a.max_tries:
                break
            if one_check(cand, a.runner, work, sig):
                prog = dict(cand, vars=used_vars(cand))
                changed = True
                print('  shrunk to %d statements' % len(prog['stmts']), flush=True)
                break
    res = run_oracle({'q': prog['stmts']}, work)['q']
    write_forms(work, 'final', prog, res[1])
    print('final program (%d statements) in %s/final.*.slang; oracle %s' % (len(prog['stmts']), work, res[1]))
    print(prog_sx(prog['stmts']))


def cmd_vkg0(a):
    """Re-run every failed vk result without debug information (-g0).  MoltenVK's SPIR-V to
    MSL translation rejects some debug-info shapes that the SPIR-V validator accepts; a result
    that passes with -g0 is recorded as `mvk-debuginfo` instead of a compiler failure."""
    for d in a.dirs:
        rpath = os.path.join(d, 'results.json')
        results = json.load(open(rpath))
        for n, rr in sorted(results.items()):
            exp = json.load(open(os.path.join(d, n + '.json')))['expected']
            for r, res in list(rr.items()):
                if '-vk-' not in r or classify(res, exp)[0] in ('agree',) or res.get('g0'):
                    continue
                again = run_named(d, n, r, '-xslang -g0')
                c, msg = classify(again, exp)
                res['g0'] = c
                if c == 'agree':
                    rr[r] = {'status': 'mvk-debuginfo', 'msg': 'passes with -g0', 'g0': c, 'first': res.get('msg', '')}
                print(d, n, r, '->', c, msg[:80], flush=True)
        json.dump(results, open(rpath, 'w'))


def cmd_one(a):
    d = os.path.dirname(os.path.abspath(a.file))
    base = os.path.basename(a.file)
    m = re.match(r'(.*)\.(main|mainc|exe|exec|comp|compc)\.slang$', base)
    if not m:
        sys.exit('name the file NAME.FORM.slang')
    print(json.dumps(run_named(d, m.group(1), a.runner)))


# ---------------------------------------------------------------- matrices in buffers

LAYOUT_OPTS = {'row': ST_LAYOUTS['row'], 'col': ST_LAYOUTS['col'], 'none': ''}


def layout_expect(target, buf, lay, r, c):
    """Word index of element (i, j) of a float RxC matrix at offset 0, per the user guide
    (a1-01-matrix-layout.md:12, :20, :65, :111-113) and the spec (`:189-192`): CPU-like
    targets ignore the layout and pack rows tightly; Vulkan honours it, with 16-byte vectors
    in a constant buffer (std140) and std430 vectors in a structured buffer.  `lay` is the
    effective layout (the declaration's modifier, else the option, else the API default,
    row-major)."""
    if target in ('cpu', 'llvm'):
        return lambda i, j: i * c + j
    def vstride(n):
        if buf == 'cb':
            return 4
        return 2 if n == 2 else 4
    if lay == 'row':
        s = vstride(c)
        return lambda i, j: i * s + j
    s = vstride(r)
    return lambda i, j: j * s + i


def cmd_layout(a):
    """One compute test per (shape, buffer kind, modifier) that reads every element of a float
    matrix whose buffer holds the words 1..64, so the output names the word each element came
    from; each test runs on cpu, llvm and vk under -matrix-layout-row-major, -column-major and
    no option."""
    os.makedirs(a.out, exist_ok=True)
    names = []
    for r in range(2, 5):
        for c in range(2, 5):
            for buf in ('cb', 'sb'):
                mods = ['', 'row_major', 'column_major'] if (r, c) in ((2, 3), (3, 2), (4, 4), (3, 4)) else ['']
                for mod in mods:
                    n = 'L%d%d%s%s' % (r, c, buf, {'': '', 'row_major': 'R', 'column_major': 'C'}[mod])
                    words = ' '.join('%d.0' % (k + 1) if buf == 'cb' else str(k + 1) for k in range(64))
                    lines = []
                    for t in ST_TARGETS:
                        for lay in ('row', 'col', 'none'):
                            lines.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type %s'
                                         % (t, LAYOUT_OPTS[lay]))
                    lines.append('struct S { %s float%dx%d m; float4 pad[4]; };' % (mod, r, c))
                    if buf == 'cb':
                        lines.append('//TEST_INPUT:cbuffer(data=[%s]):name=cb' % words)
                        lines.append('ConstantBuffer<S> cb;')
                        acc = 'cb.m'
                    else:
                        lines.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=sb' % words)
                        lines.append('RWStructuredBuffer<S> sb;')
                        acc = 'sb[0].m'
                    lines.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outB' % ' '.join(['0'] * (r * c)))
                    lines.append('RWStructuredBuffer<int> outB;')
                    lines.append('[numthreads(1,1,1)] void computeMain() {')
                    for i in range(r):
                        for j in range(c):
                            # the structured buffer holds integer words: read the bits back
                            val = 'int(%s[%d][%d])' % (acc, i, j) if buf == 'cb' else 'asint(%s[%d][%d])' % (acc, i, j)
                            lines.append('    outB[%d] = %s;' % (i * c + j, val))
                    lines.append('}')
                    # a check that never matches makes slang-test keep the actual output
                    lines.append('// CHECK: NEVER_MATCHES')
                    open(os.path.join(a.out, n + '.slang'), 'w').write('\n'.join(lines) + '\n')
                    names.append((n, r, c, buf, mod))
    td = os.path.join(TESTDIR, 'layout')
    os.makedirs(td, exist_ok=True)
    for n, *_ in names:
        shutil.copy(os.path.join(a.out, n + '.slang'), td)
    rel = os.path.relpath(td, REPO)
    # slang-test stops scheduling after 32 consecutive failures and every test here fails on
    # purpose, so each file (9 tests) runs in its own slang-test process, at most 4 at a time.
    from concurrent.futures import ThreadPoolExecutor

    def one(n):
        rc, out, err, t = sh([BIN + '/slang-test', '-server-count', '1', rel + '/' + n + '.slang'],
                             timeout=1200, cwd=REPO)
        return out + err
    with ThreadPoolExecutor(4) as ex:
        log = ''.join(ex.map(one, [x[0] for x in names]))
    open(os.path.join(a.out, 'slang-test.log'), 'w').write(log)
    report = []
    combos = [(t, lay) for t in ST_TARGETS for lay in ('row', 'col', 'none')]
    for n, r, c, buf, mod in names:
        for i, (tg, lay) in enumerate(combos):
            act = os.path.join(td, '%s.slang%s.%s.actual.txt' % (n, '' if i == 0 else '.%d' % i, tg))
            eff = {'row_major': 'row', 'column_major': 'col'}.get(mod, 'row' if lay == 'none' else lay)
            f = layout_expect(tg, buf, eff, r, c)
            exp = [f(i2, j2) + 1 for i2 in range(r) for j2 in range(c)]
            if not os.path.exists(act):
                # slang-test only writes the actual output when the check fails: no file and a
                # pass line means the output matched nothing we can see, so record it as such.
                full = "'%s/%s.slang%s (%s)'" % (rel, n, '' if i == 0 else '.%d' % i, tg)
                st = 'passed-empty-check' if re.search(r'^passed test: ' + re.escape(full), log, re.M) else 'no-output'
                report.append({'name': n, 'target': tg, 'layout': lay, 'mod': mod, 'status': st, 'expected': exp})
                continue
            res = actual_result(act)
            got = res.get('out')
            report.append({'name': n, 'r': r, 'c': c, 'buf': buf, 'mod': mod, 'target': tg, 'layout': lay,
                           'status': res['status'], 'got': got, 'expected': exp, 'agree': got == exp,
                           'msg': res.get('msg', '')})
    shutil.rmtree(td)
    try:
        os.rmdir(TESTDIR)
    except OSError:
        pass
    json.dump(report, open(os.path.join(a.out, 'layout.json'), 'w'), indent=0)
    for x in report:
        if not x.get('agree'):
            print(x['name'], x['target'], x['layout'], x['mod'] or '-', x['status'], 'got', x.get('got'),
                  'doc', x.get('expected'), x.get('msg', '')[:80])
    print('agree %d of %d' % (sum(1 for x in report if x.get('agree')), len(report)))


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd')
    g = sp.add_parser('gen')
    g.add_argument('--seed', type=int, required=True)
    g.add_argument('--count', type=int, default=50)
    g.add_argument('--out', required=True)
    g.add_argument('--profile', default='std', choices=['std', 'one'])
    g.add_argument('--avoid', default='', help='comma list: intmul, booltrans')
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=4)
    r.add_argument('--runners', default='')
    rp = sp.add_parser('report')
    rp.add_argument('dirs', nargs='+')
    s = sp.add_parser('shrink')
    s.add_argument('dir')
    s.add_argument('name')
    s.add_argument('runner')
    s.add_argument('--max-tries', type=int, default=400)
    o = sp.add_parser('one')
    o.add_argument('file')
    o.add_argument('runner')
    v = sp.add_parser('vkg0')
    v.add_argument('dirs', nargs='+')
    l = sp.add_parser('layout')
    l.add_argument('--out', required=True)
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'report': cmd_report, 'shrink': cmd_shrink, 'one': cmd_one,
     'layout': cmd_layout, 'vkg0': cmd_vkg0}[a.cmd](a)


if __name__ == '__main__':
    main()

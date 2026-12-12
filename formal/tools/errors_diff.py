#!/usr/bin/env python3
"""Differential harness for error handling (`throws`, `try`, `throw`, `do`/`catch`, `defer`),
`Optional<int>` and the return shapes of throwing functions.

Every generated program has a description in the input language of `errors-oracle`
(formal/Slang/Errors/Oracle.lean) and is rendered as Slang in four forms:

  NAME.main.slang   `void main()` printing through `emit`               -> slangi
  NAME.exe.slang    `export __extern_cpp int main()`                    -> slangc -target exe, run
  NAME.comp.slang   compute shader, inputs read from a buffer,          -> slang-test cpu/llvm/vk,
                    `emit` appends to the output buffer                    Metal (mtlrun), compile-only
                                                                           hlsl+dxc, glsl+glslang,
                                                                           spirv (validated), wgsl, metal
  NAME.compc.slang  compute shader, the same inputs as literals         -> slang-test cpu/llvm/vk

The oracle gives two expected traces: `spec` (deferred statements of the scopes an error leaves
run after the `catch` body, as statements-defer.md says) and `unwind` (they run as the error
leaves each scope, before the `catch` body). A runner result is classified as
  agree          equal to `spec`
  unwind-order   different from `spec`, equal to `unwind`
  differ         equal to neither
  error          the compiler or the program failed (message kept)
  timeout        no result within the limit (60 s per compile, 120 s per slang-test run)

Usage (from the repository root, `python3 -I formal/tools/errors_diff.py ...`):
  gen    DIR --seed S --count N [--allow hang,sibling]
  run    DIR [--jobs 4] [--runners slangi,exe,st,metal,hlsl,glsl,spirv,wgsl]
  shrink DIR NAME RUNNER
  report DIR

By default the generator avoids three shapes that are already known to fail (a `do`/`catch`
inside a deferred statement: when a clause can never be entered and branches, the compiler
crashes; a `throw` whose handler is a catch-all clause: the compiler crashes; (a `try`/`throw`
whose two innermost enclosing `catch` clauses both do not match: the compiler hangs; a
`try`/`throw` in a clause body that a later clause of the same `do` matches: the compiler
routes it to that clause). `--allow` turns them back on.
"""

import argparse
import collections
import concurrent.futures
import json
import os
import random
import re
import shutil
import subprocess
import sys
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.join(REPO, 'build', 'Debug', 'bin')
LIB = os.path.join(REPO, 'build', 'Debug', 'lib')
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'errors-oracle')
TESTDIR = os.path.join(REPO, 'tests', 'lean-verify-errors')
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'errors')
MTLRUN = os.path.join(SCRATCH, 'bin', 'mtlrun')
ENV = dict(os.environ, DYLD_LIBRARY_PATH=LIB, LD_LIBRARY_PATH=LIB)
M32 = 0xffffffff
NOUT = 64           # output buffer words: count, then up to 63 values
COMPILE_T = 60
ST_T = 120

# error types: id -> (Slang type, how a payload is thrown, how the handler reads it)
ETYPES = {
    0: ('E0', 'enum'),
    1: ('int', 'int'),
    2: ('SErr', 'struct'),
    3: ('E3', 'enum'),
    4: ('uint', 'uint'),
}
SHAPES = ['int', 'struct', 'vec', 'arr', 'tuple', 'void', 'opt']
KINDS = ['plain', 'generic', 'iface']
INTV = [1, 2, 3, 4, 5]   # int variables (0 is the parameter)
OPTV = [6, 7]            # Optional<int> variables
LOOPV = [8, 9]           # loop counters


# ============================================================== program generation

class Fn:
    def __init__(self, idx, throws, shape, kind):
        self.idx, self.throws, self.shape, self.kind = idx, throws, shape, kind
        self.body = None


class Ctx:
    """Static context of a statement while generating."""

    def __init__(self, fn, chain, ctx, loop, in_defer, ldepth):
        self.fn = fn            # Fn or None for main
        self.chain = chain      # compiler's CatchHandler chain: list of clause types, innermost first
        self.ctx = ctx          # documents' handler stack: list of clause-type lists, innermost first
        self.loop = loop        # inside a loop (break/continue allowed)
        self.in_defer = in_defer
        self.ldepth = ldepth

    def with_(self, **kw):
        c = Ctx(self.fn, self.chain, self.ctx, self.loop, self.in_defer, self.ldepth)
        c.no_catch = getattr(self, 'no_catch', False)
        for k, v in kw.items():
            setattr(c, k, v)
        return c

    def fthrows(self):
        return None if (self.fn is None or self.in_defer) else self.fn.throws


def clause_match(t, ty):
    return t is None or t == ty


def first_match(entries, ty):
    """entries: (clause id, clause type) pairs, innermost first."""
    for cid, t in entries:
        if clause_match(t, ty):
            return cid
    return None


def chain_ok(chain, ty):
    """Whether the compiler's search (findErrorHandler as written) returns for this chain."""
    if not chain or clause_match(chain[0][1], ty) or len(chain) == 1:
        return True
    return clause_match(chain[1][1], ty)


class Gen:
    def __init__(self, rng, allow):
        self.rng = rng
        self.allow = allow
        self.sibling = False   # a site whose compiler-chosen clause differs from the documents'
        self.hang = False      # a site where the compiler's search does not return
        self.nclause = 0
        self.throwall = False

    def can_throw(self, c, ty):
        """As can_raise, for a `throw` statement: a `throw` whose handler is a catch-all clause
        is known to crash the compiler (the branch passes the error to a block without a
        parameter), so it is avoided unless allowed."""
        if not self.can_raise(c, ty):
            return False
        cid = first_match(c.chain, ty)
        if cid is not None and dict(c.chain)[cid] is None:
            if 'throwall' not in self.allow:
                return False
            self.throwall = True
        return True

    def can_raise(self, c, ty):
        """A `throw`/`try` of type ty is well-formed here (documents) and avoids the known shapes."""
        flat = [x for hs in c.ctx for x in hs]
        doc = first_match(flat, ty)
        if doc is None and c.fthrows() != ty:
            return False
        if not chain_ok(c.chain, ty):
            if 'hang' not in self.allow:
                return False
            self.hang = True
        elif first_match(c.chain, ty) != doc:
            if 'sibling' not in self.allow:
                return False
            self.sibling = True
        return True

    def callee_choices(self, c, want):
        lo = c.fn.idx + 1 if c.fn else 0
        out = []
        for f in self.fns[lo:]:
            if (f.shape == 'opt') != (want == 'opt'):
                continue
            if f.shape == 'void':
                continue
            if f.throws is None:
                out.append(('call', f.idx))
            elif self.can_raise(c, f.throws):
                out.append(('try', f.idx))
        return out

    def iexpr(self, c, d):
        r = self.rng
        k = r.random()
        if d <= 0 or k < 0.25:
            if r.random() < 0.5:
                return ('lit', r.randint(-9, 9))
            return ('var', r.choice([0] + INTV))
        if k < 0.42:
            op = r.choice(['add', 'sub', 'add', 'lt', 'eq'])
            return ('bin', op, self.iexpr(c, d - 1), self.iexpr(c, d - 1))
        if k < 0.47:
            return ('bin', 'mul', self.iexpr(c, d - 1), ('lit', r.randint(-2, 3)))
        if k < 0.55:
            return (r.choice(['and', 'or']), self.iexpr(c, d - 1), self.iexpr(c, d - 1))
        if k < 0.62:
            return ('cond', self.iexpr(c, d - 1), self.iexpr(c, d - 1), self.iexpr(c, d - 1))
        if k < 0.68:
            o = r.choice(OPTV)
            if r.random() < 0.5:
                return ('has', ('var', o))
            return ('cond', ('has', ('var', o)), ('val', ('var', o)), ('lit', r.randint(-5, 5)))
        ch = self.callee_choices(c, 'int')
        if ch:
            kind, f = r.choice(ch)
            return (kind, f, self.iexpr(c, d - 1))
        return ('lit', r.randint(-9, 9))

    def oexpr(self, c, d):
        r = self.rng
        k = r.random()
        if k < 0.25:
            return ('none',)
        if k < 0.5:
            return ('some', self.iexpr(c, d - 1))
        if k < 0.6:
            return ('var', r.choice(OPTV))
        ch = self.callee_choices(c, 'opt')
        if ch:
            kind, f = r.choice(ch)
            return (kind, f, self.iexpr(c, d - 1))
        return ('some', self.iexpr(c, d - 1))

    def payload(self, ty, c):
        r = self.rng
        kind = ETYPES[ty][1]
        if kind in ('enum',):
            return ('lit', r.randint(0, 3))
        if kind == 'uint':
            return ('lit', r.randint(0, 9))
        return self.iexpr(c, 1)

    # ---------------------------------------------------------- statements
    def stmts(self, c, d, n=None):
        r = self.rng
        n = n if n is not None else r.randint(1, 3)
        out = [self.stmt(c, d) for _ in range(n)]
        return seq(out)

    def stmt(self, c, d):
        r = self.rng
        k = r.random()
        if d <= 0 or k < 0.18:
            if r.random() < 0.6:
                return ('emit', self.iexpr(c, 2))
            return ('set', r.choice(INTV), self.iexpr(c, 2))
        if k < 0.24:
            return ('set', r.choice(OPTV), self.oexpr(c, 2))
        if k < 0.34:
            return ('if', self.iexpr(c, 1), self.stmts(c, d - 1), self.stmts(c, d - 1, r.randint(0, 2)))
        if k < 0.40:
            x = r.choice(INTV)
            return ('iflet', x, ('var', r.choice(OPTV)), seq([('emit', ('var', x)), self.stmts(c, d - 1)]),
                    self.stmts(c, d - 1, r.randint(0, 1)))
        if k < 0.50 and c.ldepth < 2:
            lv = LOOPV[c.ldepth]
            body = self.stmts(c.with_(loop=True, ldepth=c.ldepth + 1), d - 1)
            body = seq([('set', lv, ('bin', 'add', ('var', lv), ('lit', 1))), body])
            return seq([('set', lv, ('lit', 0)),
                        ('while', ('bin', 'lt', ('var', lv), ('lit', r.randint(1, 4))), body)])
        if k < 0.55 and c.loop:
            return ('if', self.iexpr(c, 1), seq([('emit', ('lit', r.randint(50, 59))), (r.choice(['brk', 'cont']),)]),
                    ('skip',))
        if k < 0.61 and not c.in_defer and c.fn is not None:
            return ('if', self.iexpr(c, 1), self.ret(c), ('skip',))
        if k < 0.70:
            tys = [t for t in ETYPES if self.can_throw(c, t)]
            if tys:
                ty = r.choice(tys)
                return ('if', self.iexpr(c, 1), seq([('emit', ('lit', 70 + ty)), ('throw', ty, self.payload(ty, c))]),
                        ('skip',))
        if k < 0.80 and not c.in_defer:
            # defer: the body may not leave by break/continue/return/throw; a try inside must be
            # caught inside
            dc = c.with_(in_defer=True, loop=False, ctx=[], chain=[])
            dc.no_catch = 'defercatch' not in self.allow
            body = seq([('emit', ('lit', r.randint(100, 199))), self.stmts(dc, min(d - 1, 1), r.randint(0, 1))])
            return ('defer', body)
        if k < 0.95 and not getattr(c, 'no_catch', False):
            return self.docatch(c, d)
        return ('block', self.stmts(c, d - 1))

    def docatch(self, c, d):
        r = self.rng
        nt = r.randint(1, 3)
        tys = r.sample(sorted(ETYPES), nt)
        if r.random() < 0.25:
            tys = tys[:-1] + [None]          # a catch-all last
        # compiler chain inside the body: clauses innermost-first = source order
        ents = []
        for t in tys:
            self.nclause += 1
            ents.append((self.nclause, t))
        # the compiler nests the clauses: inside the body the chain is the clauses in source
        # order; inside the body of clause i it is the later clauses of the same `do`
        bc = c.with_(ctx=[ents] + c.ctx, chain=ents + c.chain)
        body = self.stmts(bc, d - 1)
        hs = []
        for i, t in enumerate(tys):
            hc = c.with_(chain=ents[i + 1:] + c.chain)
            x = r.choice(INTV)
            hb = seq([('emit', ('lit', 200 + (t if t is not None else 9))),
                      ('emit', ('var', x)) if t is not None else ('skip',),
                      self.stmts(hc, d - 1, r.randint(0, 2))])
            hs.append((t, x, hb))
        return ('catch', body, hs)

    def ret(self, c):
        f = c.fn
        if f.shape == 'void':
            return ('ret', ('lit', 0))
        if f.shape == 'opt':
            return ('ret', self.oexpr(c, 1))
        return ('ret', self.iexpr(c, 2))

    def program(self, name, ninputs=3):
        r = self.rng
        nf = r.randint(2, 5)
        self.fns = []
        for i in range(nf):
            throws = r.choice(list(ETYPES)) if r.random() < 0.8 else None
            shape = r.choice(SHAPES)
            kind = r.choice(KINDS) if throws is not None else 'plain'
            if shape == 'void' and kind != 'plain':
                kind = 'plain'
            self.fns.append(Fn(i, throws, shape, kind))
        for f in reversed(self.fns):
            c = Ctx(f, [], [], False, False, 0)
            pre = [('set', 6, ('none',)), ('set', 7, ('some', ('var', 0)))]
            body = self.stmts(c, 3, r.randint(1, 3))
            f.body = seq(pre + [body, self.ret(c)])
        # void functions are called as statements from main
        c = Ctx(None, [], [], False, False, 0)
        self.inputs = [r.randint(-6, 6) for _ in range(ninputs)]
        pre = [('set', INTV[i], ('inp', i)) for i in range(ninputs)]
        pre += [('set', 6, ('none',)), ('set', 7, ('some', ('lit', r.randint(-5, 5))))]
        body = self.stmts(c, 3, r.randint(2, 4))
        vcalls = []
        for f in self.fns:
            if f.shape == 'void':
                if f.throws is None:
                    vcalls.append(('vcall', f.idx, self.iexpr(c, 1)))
                else:
                    self.nclause += 1
                    ent = (self.nclause, f.throws)
                    cc = c.with_(ctx=[[ent]] + c.ctx, chain=[ent] + c.chain)
                    vcalls.append(('catch', ('vtry', f.idx, self.iexpr(cc, 1)),
                                   [(f.throws, 5, seq([('emit', ('lit', 290)), ('emit', ('var', 5))]))]))
        main = seq(pre + [body] + vcalls + [('emit', ('var', 1)), ('emit', ('var', 2))])
        return {'name': name, 'fns': [(f.throws, f.shape, f.kind, f.body) for f in self.fns],
                'main': main, 'inputs': self.inputs, 'hang': self.hang, 'sibling': self.sibling,
                'throwall': self.throwall}


def seq(xs):
    xs = [x for x in xs if x != ('skip',)]
    if not xs:
        return ('skip',)
    out = xs[-1]
    for x in reversed(xs[:-1]):
        out = ('seq', x, out)
    return out


# ============================================================== oracle description

def tok_e(e, inputs):
    t = e[0]
    if t == 'lit':
        return 'lit %d' % e[1]
    if t == 'inp':
        return 'lit %d' % inputs[e[1]]
    if t == 'var':
        return 'var %d' % e[1]
    if t == 'bin':
        return 'bin %s %s %s' % (e[1], tok_e(e[2], inputs), tok_e(e[3], inputs))
    if t in ('and', 'or'):
        return '%s %s %s' % (t, tok_e(e[1], inputs), tok_e(e[2], inputs))
    if t == 'cond':
        return 'cond %s %s %s' % tuple(tok_e(x, inputs) for x in e[1:])
    if t in ('call', 'try'):
        return '%s %d %s' % (t, e[1], tok_e(e[2], inputs))
    if t == 'none':
        return 'none'
    if t in ('some', 'has', 'val'):
        return '%s %s' % (t, tok_e(e[1], inputs))
    raise ValueError(e)


def tok_s(s, inputs):
    t = s[0]
    if t in ('skip', 'brk', 'cont'):
        return t
    if t == 'seq':
        return 'seq %s %s' % (tok_s(s[1], inputs), tok_s(s[2], inputs))
    if t == 'set':
        return 'set %d %s' % (s[1], tok_e(s[2], inputs))
    if t == 'emit':
        return 'emit %s' % tok_e(s[1], inputs)
    if t == 'if':
        return 'if %s %s %s' % (tok_e(s[1], inputs), tok_s(s[2], inputs), tok_s(s[3], inputs))
    if t == 'iflet':
        return 'iflet %d %s %s %s' % (s[1], tok_e(s[2], inputs), tok_s(s[3], inputs), tok_s(s[4], inputs))
    if t == 'while':
        return 'while %s %s' % (tok_e(s[1], inputs), tok_s(s[2], inputs))
    if t == 'ret':
        return 'ret %s' % tok_e(s[1], inputs)
    if t == 'throw':
        return 'throw %d %s' % (s[1], tok_e(s[2], inputs))
    if t in ('block', 'defer'):
        return '%s %s' % (t, tok_s(s[1], inputs))
    if t == 'catch':
        hs = ' '.join('h %s %d %s' % ('*' if ty is None else ty, x, tok_s(h, inputs)) for ty, x, h in s[2])
        return 'catch %s %d %s' % (tok_s(s[1], inputs), len(s[2]), hs)
    if t == 'vcall':
        return 'set 5 call %d %s' % (s[1], tok_e(s[2], inputs))
    if t == 'vtry':
        return 'set 5 try %d %s' % (s[1], tok_e(s[2], inputs))
    raise ValueError(s)


def description(p):
    lines = ['prog ' + p['name']]
    for throws, shape, kind, body in p['fns']:
        lines.append('fn %s %s' % ('-' if throws is None else throws, tok_s(body, p['inputs'])))
    lines.append('main ' + tok_s(p['main'], p['inputs']))
    return lines


def run_oracle(descs, path):
    with open(path, 'w') as f:
        f.write('\n'.join(descs) + '\n')
    try:
        out = subprocess.run([ORACLE, path], capture_output=True, text=True, check=True, timeout=120).stdout
    except subprocess.TimeoutExpired:
        name = descs[0].split()[1]
        return {name: {'error': 'oracle timeout'}}
    res = {}
    for l in out.splitlines():
        m = re.match(r'(\S+) (spec|unwind) (.*?) : ?(.*)$', l)
        if not m:
            res.setdefault(l.split()[0], {})['error'] = l
            continue
        res.setdefault(m.group(1), {})[m.group(2)] = {'outcome': m.group(3),
                                                       'trace': [int(x) for x in m.group(4).split()]}
    return res


# ============================================================== Slang rendering

def free_brk(s):
    """Whether statement s contains a `break` that is not inside a loop of s."""
    t = s[0]
    if t == 'brk':
        return True
    if t == 'while':
        return False
    if t == 'catch':
        return free_brk(s[1]) or any(free_brk(h) for _, _, h in s[2])
    return any(free_brk(x) for x in s[1:] if isinstance(x, tuple) and x and isinstance(x[0], str))


class R:
    """Renders one program in one form."""

    def __init__(self, p, form, variant):
        self.p, self.form, self.v = p, form, variant
        self.tmp = 0

    def fresh(self, pre):
        self.tmp += 1
        return '%s%d' % (pre, self.tmp)

    def var(self, x):
        if x in OPTV:
            if x == 7 and self.v['optstore'] == 'field':
                return 'ob.o'
            if x == 7 and self.v['optstore'] == 'array':
                return 'oa[1]'
            return 'o%d' % x
        return 'v%d' % x

    def call(self, f, arg, tried):
        throws, shape, kind, _ = self.p['fns'][f]
        if kind == 'generic':
            c = 'f%d<%d>(%s)' % (f, f + 2, arg)
        elif kind == 'iface':
            c = 'callF%d(F%d(), %s)' % (f, f, arg)
        else:
            c = 'f%d(%s)' % (f, arg)
        if tried:
            c = '(try %s)' % c
        if shape in ('int', 'opt', 'void'):
            return c
        return 'un%s(%s)' % (shape, c)

    def e(self, e):
        t = e[0]
        if t == 'lit':
            return '(%d)' % e[1]
        if t == 'inp':
            if self.form == 'compc':
                return '(%d)' % self.p['inputs'][e[1]]
            return 'inp(%d)' % e[1]
        if t == 'var':
            return self.var(e[1])
        if t == 'bin':
            a, b = self.e(e[2]), self.e(e[3])
            op = {'add': '+', 'sub': '-', 'mul': '*'}.get(e[1])
            if op:
                return '(%s %s %s)' % (a, op, b)
            return '((%s %s %s) ? 1 : 0)' % (a, '<' if e[1] == 'lt' else '==', b)
        if t in ('and', 'or'):
            return '(((%s != 0) %s (%s != 0)) ? 1 : 0)' % (self.e(e[1]), '&&' if t == 'and' else '||', self.e(e[2]))
        if t == 'cond':
            return '((%s != 0) ? %s : %s)' % (self.e(e[1]), self.e(e[2]), self.e(e[3]))
        if t == 'call':
            return self.call(e[1], self.e(e[2]), False)
        if t == 'try':
            return self.call(e[1], self.e(e[2]), True)
        if t == 'none':
            return 'none'
        if t == 'some':
            return 'someI(%s)' % self.e(e[1])
        if t == 'has':
            o = self.e(e[1])
            form = self.v['has']
            if form == 'ne':
                return '((%s != none) ? 1 : 0)' % o
            if form == 'eq':
                return '((%s == none) ? 0 : 1)' % o
            return '(%s.hasValue ? 1 : 0)' % o
        if t == 'val':
            return '%s.value' % self.e(e[1])
        raise ValueError(e)

    def s(self, s, ind, fn):
        t = s[0]
        p = '    ' * ind
        if t == 'skip':
            return []
        if t == 'seq':
            return self.s(s[1], ind, fn) + self.s(s[2], ind, fn)
        if t == 'set':
            return [p + '%s = %s;' % (self.var(s[1]), self.e(s[2]))]
        if t == 'emit':
            return [p + 'emit(%s);' % self.e(s[1])]
        if t == 'if' and self.form != 'main' and self.v.get('switch') and \
                not free_brk(s[2]) and not free_brk(s[3]):
            # slangi has no `switch`; the other forms print some `if`s as a two-way `switch`.
            # A `break` that leaves the enclosing loop would leave the `switch` instead, so
            # only branches without such a `break` are printed this way.
            out = [p + 'switch ((%s != 0) ? 1 : 0)' % self.e(s[1]), p + '{', p + 'case 1:', p + '    {']
            out += self.s(s[2], ind + 2, fn) + [p + '    }', p + '    break;', p + 'default:', p + '    {']
            out += self.s(s[3], ind + 2, fn) + [p + '    }', p + '    break;', p + '}']
            return out
        if t == 'if':
            out = [p + 'if (%s != 0)' % self.e(s[1]), p + '{'] + self.s(s[2], ind + 1, fn) + [p + '}']
            els = self.s(s[3], ind + 1, fn)
            if els:
                out += [p + 'else', p + '{'] + els + [p + '}']
            return out
        if t == 'iflet':
            n = self.fresh('t')
            out = [p + 'if (let %s = %s)' % (n, self.e(s[2])), p + '{', p + '    %s = %s;' % (self.var(s[1]), n)]
            out += self.s(s[3], ind + 1, fn) + [p + '}']
            els = self.s(s[4], ind + 1, fn)
            if els:
                out += [p + 'else', p + '{'] + els + [p + '}']
            return out
        if t == 'while':
            return [p + 'while (%s != 0)' % self.e(s[1]), p + '{'] + self.s(s[2], ind + 1, fn) + [p + '}']
        if t == 'brk':
            return [p + 'break;']
        if t == 'cont':
            return [p + 'continue;']
        if t == 'ret':
            if fn is not None and fn[1] == 'void':
                return [p + 'return;']
            return [p + 'return %s;' % self.wrap_ret(fn, self.e(s[1]))]
        if t == 'throw':
            ty, e = s[1], s[2]
            kind = ETYPES[ty][1]
            if kind == 'enum':
                val = '%s.V%d' % (ETYPES[ty][0], e[1])
            elif kind == 'uint':
                val = '%du' % e[1]
            elif kind == 'struct':
                val = 'mkSErr(%s)' % self.e(e)
            else:
                val = self.e(e)
            return [p + 'throw %s;' % val]
        if t == 'block':
            return [p + '{'] + self.s(s[1], ind + 1, fn) + [p + '}']
        if t == 'defer':
            return [p + 'defer', p + '{'] + self.s(s[1], ind + 1, fn) + [p + '}']
        if t == 'catch':
            out = [p + 'do', p + '{'] + self.s(s[1], ind + 1, fn) + [p + '}']
            for ty, x, h in s[2]:
                if ty is None:
                    out += [p + 'catch', p + '{']
                else:
                    en = self.fresh('err')
                    tn, kind = ETYPES[ty]
                    rd = {'enum': 'int(%s)' % en, 'uint': 'int(%s)' % en, 'struct': '%s.code' % en,
                          'int': en}[kind]
                    if self.v['catchdecl'] == 'c':
                        out += [p + 'catch (%s %s)' % (tn, en), p + '{']
                    else:
                        out += [p + 'catch (%s : %s)' % (en, tn), p + '{']
                    out += [p + '    %s = %s;' % (self.var(x), rd)]
                out += self.s(h, ind + 1, fn) + [p + '}']
            return out
        if t == 'vcall':
            return [p + 'f%d(%s);' % (s[1], self.e(s[2])), p + 'v5 = 0;']
        if t == 'vtry':
            return [p + 'try f%d(%s);' % (s[1], self.e(s[2])), p + 'v5 = 0;']
        raise ValueError(s)

    def wrap_ret(self, fn, val):
        shape = fn[1]
        return {'int': val, 'opt': val, 'struct': 'mkRS(%s)' % val, 'vec': 'int2(%s, 5)' % val,
                'arr': 'mkArr(%s)' % val, 'tuple': 'makeTuple(%s, 3)' % val}[shape]

    def rtype(self, shape):
        return {'int': 'int', 'opt': 'Optional<int>', 'struct': 'RS', 'vec': 'int2', 'arr': 'Arr2',
                'tuple': 'Tuple<int, int>', 'void': 'void'}[shape]

    def locals(self, ind):
        p = '    ' * ind
        out = [p + 'int %s;' % ', '.join('v%d = 0' % x for x in INTV + LOOPV)]
        out.append(p + 'Optional<int> o6 = none;')
        if self.v['optstore'] == 'field':
            out.append(p + 'OptBox ob; ob.o = none;')
        elif self.v['optstore'] == 'array':
            out.append(p + 'Optional<int> oa[2]; oa[0] = none; oa[1] = none;')
        else:
            out.append(p + 'Optional<int> o7 = none;')
        return out

    def render(self):
        p, form = self.p, self.form
        out = []
        if form in ('comp', 'compc'):
            for tg in ('cpu', 'llvm', 'vk'):
                out.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type' % tg)
            out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=inBuf' %
                       ' '.join(str(v & M32) for v in p['inputs']))
            out.append('RWStructuredBuffer<int> inBuf;')
            out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outBuf' % ' '.join(['0'] * NOUT))
            out.append('RWStructuredBuffer<int> outBuf;')
            # The count lives in a thread-private global: keeping it in outBuf[0] and reading it
            # back in a loop trips a miscompile of Apple's Metal compiler (hand-written MSL
            # reproduces it; see the report), which would hide every other result on Metal.
            out.append('static int gCount = 0;')
            out.append('void emit(int v) { outBuf[1 + gCount] = v; gCount = gCount + 1; outBuf[0] = gCount; }')
            out.append('int inp(int k) { return inBuf[k]; }')
        else:
            out.append('[noinline] void emit(int v) { printf("%d\\n", v); }')
            out.append('[noinline] int inp(int k) { int a[%d] = { %s }; return a[k]; }' %
                       (len(p['inputs']), ', '.join(str(v) for v in p['inputs'])))
        out.append('enum E0 { V0 = 0, V1 = 1, V2 = 2, V3 = 3 }')
        out.append('enum E3 { V0 = 0, V1 = 1, V2 = 2, V3 = 3 }')
        out.append('struct SErr { int code; }')
        out.append('SErr mkSErr(int c) { SErr s; s.code = c; return s; }')
        out.append('struct RS { int a; int b; }')
        out.append('RS mkRS(int a) { RS r; r.a = a; r.b = 7; return r; }')
        out.append('int unstruct(RS r) { return r.a; }')
        out.append('int unvec(int2 v) { return v.x; }')
        out.append('typedef int[2] Arr2;')
        out.append('Arr2 mkArr(int a) { Arr2 r = { a, 1 }; return r; }')
        out.append('int unarr(Arr2 a) { return a[0]; }')
        out.append('int untuple(Tuple<int, int> t) { return t._0; }')
        out.append('Optional<int> someI(int v) { return v; }')
        out.append('struct OptBox { Optional<int> o; }')
        # functions, highest index first so that callees are declared before callers
        for i in reversed(range(len(p['fns']))):
            throws, shape, kind, body = p['fns'][i]
            fn = p['fns'][i]
            thr = '' if throws is None else ' throws %s' % ETYPES[throws][0]
            rt = self.rtype(shape)
            lines = self.locals(1) + self.s(body, 1, fn)
            if kind == 'plain':
                out.append('%s f%d(int v0)%s' % (rt, i, thr))
                out += ['{'] + lines + ['}']
            elif kind == 'generic':
                out.append('%s f%d<let N : int>(int v0)%s' % (rt, i, thr))
                out += ['{'] + lines + ['}']
            else:
                out.append('interface IF%d { %s run(int v0)%s; }' % (i, rt, thr))
                out.append('struct F%d : IF%d' % (i, i))
                out.append('{')
                out.append('    %s run(int v0)%s' % (rt, thr))
                out += ['    {'] + ['    ' + l for l in lines] + ['    }']
                out.append('}')
                out.append('%s callF%d<T : IF%d>(T t, int x)%s { return try t.run(x); }' % (rt, i, i, thr))
        if form in ('comp', 'compc'):
            out.append('[numthreads(1, 1, 1)]')
            out.append('void computeMain()')
        elif form == 'exe':
            out.append('export __extern_cpp int main()')
        else:
            out.append('void main()')
        out.append('{')
        out.append('    int v0 = 0;')
        out += self.locals(1)
        out += self.s(p['main'], 1, None)
        if form == 'exe':
            out.append('    return 0;')
        out.append('}')
        return '\n'.join(out) + '\n'


def checks(trace):
    words = [len(trace)] + trace
    words += [0] * (NOUT - len(words))
    out = ['// CHECK: type: int32_t']
    for w in words:
        out.append('// CHECK-NEXT: {{^}}%d{{$}}' % w)
    return '\n'.join(out) + '\n'


# ============================================================== gen

def write_prog(d, p, oracle_res):
    meta = {'name': p['name'], 'inputs': p['inputs'], 'hang': p['hang'], 'sibling': p['sibling'],
            'spec': oracle_res['spec'], 'unwind': oracle_res['unwind'], 'desc': description(p),
            'variant': p['variant']}
    for form in ('main', 'exe', 'comp', 'compc'):
        src = R(p, form, p['variant']).render()
        if form in ('comp', 'compc'):
            src += checks(oracle_res['spec']['trace'])
        with open(os.path.join(d, '%s.%s.slang' % (p['name'], form)), 'w') as f:
            f.write(src)
    with open(os.path.join(d, p['name'] + '.json'), 'w') as f:
        json.dump(meta, f)
    with open(os.path.join(d, p['name'] + '.prog.json'), 'w') as f:
        json.dump(p, f)
    return meta


def cmd_gen(a):
    os.makedirs(a.dir, exist_ok=True)
    rng = random.Random(a.seed)
    allow = set(x for x in a.allow.split(',') if x)
    made, tries = 0, 0
    while made < a.count and tries < a.count * 20:
        tries += 1
        name = 'e_%d_%03d' % (a.seed, made)
        g = Gen(rng, allow)
        p = g.program(name)
        p['variant'] = {'has': rng.choice(['hv', 'ne', 'eq']), 'optstore': rng.choice(['local', 'field', 'array']),
                        'catchdecl': rng.choice(['m', 'c']),
                        # A separate stream, so that adding this choice leaves earlier seeds unchanged.
                        'switch': random.Random('%d/%d' % (a.seed, tries)).random() < 0.5}
        res = run_oracle(description(p), os.path.join(a.dir, name + '.desc.txt'))[name]
        if 'error' in res:
            print('oracle error', res['error'])
            continue
        sp = res['spec']
        if sp['outcome'] not in ('norm', 'ret') or len(sp['trace']) > NOUT - 1 or \
                res['unwind']['outcome'] not in ('norm', 'ret'):
            continue      # a program the documents reject (stuck), or too much output
        write_prog(a.dir, p, res)
        made += 1
    print('generated %d programs (%d tries) in %s' % (made, tries, a.dir))


# ============================================================== run

def sh(cmd, timeout=COMPILE_T, env=ENV, cwd=None):
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout, env=env, cwd=cwd)
        return p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace'), time.time() - t0
    except subprocess.TimeoutExpired:
        return 'timeout', '', '', time.time() - t0


def first_error(text):
    for pat in (r'error\[E\d+\][^\n]*', r'assert[^\n]*', r'error[^\n]*', r'abort[^\n]*'):
        m = re.search(pat, text)
        if m:
            return m.group(0)[:220]
    return text.strip()[-200:]


def printed(text):
    return [int(x) for x in re.findall(r'^(-?\d+)\s*$', text, re.M)]


def r_slangi(d, n, env_extra=None):
    f = os.path.join(d, n + '.main.slang')
    rc, out, err, t = sh([BIN + '/slangi', f], env=dict(ENV, **(env_extra or {})))
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return {'status': 'error', 'msg': 'slangi rc=%s %s' % (rc, first_error(err + out))}
    return {'status': 'ok', 'out': printed(out)}


def r_exe(d, n, env_extra=None):
    f = os.path.join(d, n + '.exe.slang')
    x = os.path.join(d, n + '.bin')
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'exe', '-o', x, '-Xgenericcpp', '-I' + os.path.join(REPO, 'include')],
                         env=dict(ENV, **(env_extra or {})))
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    rc, out, err, t = sh([x], timeout=30)
    if os.path.exists(x):
        os.remove(x)
    if rc == 'timeout':
        return {'status': 'timeout', 'msg': 'program'}
    if rc != 0:
        return {'status': 'error', 'msg': 'run rc=%s %s' % (rc, (err + out)[-200:])}
    return {'status': 'ok', 'out': printed(out)}


def r_metal(d, n, env_extra=None):
    f = os.path.join(d, n + '.comp.slang')
    m = os.path.join(d, n + '.metal')
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'metal', '-entry', 'computeMain', '-stage', 'compute', '-o', m],
                         env=dict(ENV, **(env_extra or {})))
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    meta = json.load(open(os.path.join(d, n + '.json')))
    spec = os.path.join(d, n + '.mspec')
    with open(spec, 'w') as fh:
        fh.write('buf 0 %d %s\nbuf 1 %d %s\n' % (len(meta['inputs']), ' '.join(str(w & M32) for w in meta['inputs']),
                                                 NOUT, ' '.join(['0'] * NOUT)))
    rc, out, err, t = sh([MTLRUN, m, 'computeMain', 'safe', spec], timeout=120)
    for x in (spec, m):
        if os.path.exists(x):
            os.remove(x)
    if rc == 'timeout':
        return {'status': 'timeout', 'msg': 'mtlrun'}
    if rc != 0:
        return {'status': 'error', 'msg': 'mtlrun rc=%s %s' % (rc, (err + out).strip()[:200])}
    m1 = re.search(r'^buffer\(1\):(.*)$', out, re.M)
    words = [int(x) for x in m1.group(1).split()] if m1 else []
    return {'status': 'ok', 'out': buf_trace(words)}


def buf_trace(words):
    words = [w - (1 << 32) if w >= (1 << 31) else w for w in words]
    if not words:
        return []
    c = words[0]
    if c < 0 or c > len(words) - 1:
        return ['bad count %d' % c]
    return words[1:1 + c]


def r_compile(d, n, target, env_extra=None):
    f = os.path.join(d, n + '.comp.slang')
    ext = {'hlsl': 'hlsl', 'glsl': 'comp', 'spirv': 'spv', 'wgsl': 'wgsl', 'metal': 'metal'}[target]
    o = os.path.join(d, '%s.%s' % (n, ext))
    extra = ['-profile', 'cs_6_2'] if target == 'hlsl' else []
    env = dict(ENV, **(env_extra or {}))
    if target == 'spirv':
        env['SLANG_RUN_SPIRV_VALIDATION'] = '1'
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', target, '-entry', 'computeMain', '-stage', 'compute',
                          '-o', o] + extra, env=env)
    if rc == 'timeout':
        res = {'status': 'timeout'}
    elif rc != 0:
        res = {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    else:
        res = {'status': 'ok'}
        if target == 'hlsl':
            rc, out, err, t = sh(['dxc', '-T', 'cs_6_2', '-E', 'computeMain', o, '-Fo', o + '.dxil'])
            if rc != 0:
                res = {'status': 'error', 'msg': 'dxc: ' + first_error(err + out)}
        elif target == 'glsl':
            rc, out, err, t = sh(['glslangValidator', '-V', '--target-env', 'vulkan1.2', '-S', 'comp', o,
                                  '-o', o + '.spv'])
            if rc != 0:
                m = re.search(r'ERROR: [^\n]*', out + err)
                res = {'status': 'error', 'msg': 'glslang: ' + (m.group(0) if m else first_error(out + err))}
    for x in (o, o + '.dxil', o + '.spv'):
        if os.path.exists(x):
            os.remove(x)
    return res


LOCAL = {
    'slangi': r_slangi, 'exe': r_exe, 'metal': r_metal,
    'hlsl': lambda d, n, e=None: r_compile(d, n, 'hlsl', e), 'glsl': lambda d, n, e=None: r_compile(d, n, 'glsl', e),
    'spirv': lambda d, n, e=None: r_compile(d, n, 'spirv', e), 'wgsl': lambda d, n, e=None: r_compile(d, n, 'wgsl', e),
    'metalc': lambda d, n, e=None: r_compile(d, n, 'metal', e),
}
ST_TARGETS = ['cpu', 'llvm', 'vk']


def actual_result(path):
    txt = open(path, errors='replace').read()
    if not txt.startswith('type:'):
        return {'status': 'error', 'msg': first_error(txt)}
    return {'status': 'ok', 'out': buf_trace([int(x) & M32 for x in re.findall(r'^\s*(-?\d+)\s*$', txt, re.M)])}


def one_st(d, n, key):
    """Run one slang-test target of one form alone (unambiguous log), with a time limit."""
    pre, tg = key.split('-')
    form = 'comp' if pre == 'st' else 'compc'
    src = open(os.path.join(d, '%s.%s.slang' % (n, form))).read()
    lines = [l for l in src.splitlines() if not l.startswith('//TEST:')]
    lines.insert(0, '//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type' % tg)
    td = os.path.join(TESTDIR, 'one_%d_%s_%s' % (os.getpid(), n, key))
    os.makedirs(td, exist_ok=True)
    f = os.path.join(td, '%s_%s.slang' % (n, form))
    with open(f, 'w') as fh:
        fh.write('\n'.join(lines) + '\n')
    rel = os.path.relpath(f, REPO)
    rc, out, err, t = sh([BIN + '/slang-test', rel], timeout=ST_T, cwd=REPO)
    act = f + '.%s.actual.txt' % tg
    if rc == 'timeout':
        res = {'status': 'timeout'}
    elif re.search(r'^passed test', out + err, re.M):
        res = {'status': 'ok', 'out': 'expected'}
    elif os.path.exists(act):
        res = actual_result(act)
        if res['status'] == 'error':
            res['msg'] = first_error(out + err + open(act, errors='replace').read())
    elif re.search(r'ignored test', out + err):
        res = {'status': 'skip', 'msg': 'ignored'}
    else:
        res = {'status': 'error', 'msg': first_error(out + err)}
    shutil.rmtree(td, ignore_errors=True)
    if os.path.isdir(TESTDIR) and not os.listdir(TESTDIR):
        os.rmdir(TESTDIR)
    return res


def classify(meta, res):
    if res['status'] in ('skip', 'timeout'):
        return res['status'], res.get('msg', '')
    if res['status'] == 'error':
        return 'error', res.get('msg', '')
    if 'out' not in res:
        return 'compiled', ''
    got = res['out']
    if got == 'expected':
        return 'agree', ''
    if got == meta['spec']['trace']:
        return 'agree', ''
    if got == meta['unwind']['trace']:
        return 'unwind-order', ''
    return 'differ', 'got %s expected %s' % (got[:12], meta['spec']['trace'][:12])


def cmd_run(a):
    names = sorted(f[:-5] for f in os.listdir(a.dir)
                   if f.endswith('.json') and not f.endswith('.prog.json') and not f.startswith('results'))
    runners = a.runners.split(',')
    results = collections.defaultdict(dict)
    rpath = os.path.join(a.dir, 'results.json')
    if os.path.exists(rpath) and not a.fresh:
        for k, v in json.load(open(rpath)).items():
            results[k].update(v)
    jobs = []
    for n in names:
        for r in runners:
            if r == 'st':
                for key in ('st-cpu', 'st-llvm', 'st-vk', 'stc-cpu', 'stc-llvm', 'stc-vk'):
                    if key not in results[n]:
                        jobs.append((n, key))
            elif r not in results[n]:
                jobs.append((n, r))
    t0 = time.time()
    with concurrent.futures.ThreadPoolExecutor(min(a.jobs, 4)) as ex:
        futs = {}
        for n, r in jobs:
            fn = (lambda n=n, r=r: one_st(a.dir, n, r)) if '-' in r else (lambda n=n, r=r: LOCAL[r](a.dir, n))
            futs[ex.submit(fn)] = (n, r)
        done = 0
        for fut in concurrent.futures.as_completed(futs):
            n, r = futs[fut]
            try:
                results[n][r] = fut.result()
            except Exception as e:  # keep going; record the harness failure
                results[n][r] = {'status': 'error', 'msg': 'harness: %r' % e}
            done += 1
            if done % 50 == 0:
                with open(rpath, 'w') as f:
                    json.dump(results, f, indent=1)
                print('  %d/%d results (%.0f s)' % (done, len(jobs), time.time() - t0), flush=True)
    with open(rpath, 'w') as f:
        json.dump(results, f, indent=1)
    cmd_report(a)


# ============================================================== shrink

def subterms_s(s):
    """Candidate replacements for statement s (smaller statements)."""
    t = s[0]
    out = [('skip',)]
    if t == 'seq':
        out += [s[1], s[2]] + [('seq', x, s[2]) for x in subterms_s(s[1])] + [('seq', s[1], x) for x in subterms_s(s[2])]
    elif t == 'if':
        out += [s[2], s[3]] + [('if', s[1], x, s[3]) for x in subterms_s(s[2])] + [('if', s[1], s[2], x) for x in subterms_s(s[3])]
        out += [('if', e, s[2], s[3]) for e in subterms_e(s[1])]
    elif t == 'iflet':
        out += [('iflet', s[1], s[2], x, s[4]) for x in subterms_s(s[3])] + [('iflet', s[1], s[2], s[3], x) for x in subterms_s(s[4])]
    elif t == 'while':
        out += [('while', s[1], x) for x in subterms_s(s[2])]
    elif t in ('block', 'defer'):
        out += [s[1]] + [(t, x) for x in subterms_s(s[1])]
    elif t == 'catch':
        hs = list(s[2])
        out += [s[1]] + [('catch', x, s[2]) for x in subterms_s(s[1])]
        for i, (ty, x, h) in enumerate(hs):
            if len(hs) > 1:
                out.append(('catch', s[1], tuple(hs[:i] + hs[i + 1:])))
            for hh in subterms_s(h):
                out.append(('catch', s[1], tuple(hs[:i] + [(ty, x, hh)] + hs[i + 1:])))
    elif t in ('set', 'emit'):
        out += [(t,) + s[1:-1] + (e,) for e in subterms_e(s[-1])]
    elif t == 'ret':
        out = [('ret', e) for e in subterms_e(s[1])]
    elif t == 'throw':
        out += [('throw', s[1], e) for e in subterms_e(s[2]) if e[0] == 'lit']
    return out


def subterms_e(e):
    t = e[0]
    out = []
    if t in ('lit', 'var', 'none', 'inp'):
        return [('lit', 0)] if e != ('lit', 0) and t != 'none' else []
    out.append(('lit', 0) if t not in ('some',) else ('none',))
    if t == 'bin':
        out += [e[2], e[3]]
    elif t in ('and', 'or'):
        out += [e[1], e[2]]
    elif t == 'cond':
        out += [e[2], e[3]]
    elif t in ('call', 'try'):
        out += [(t, e[1], x) for x in subterms_e(e[2])]
    return out


def cmd_shrink(a):
    """Greedy shrinking: replace sub-statements and sub-expressions of every function and of
    main by smaller ones while RUNNER still disagrees with the oracle the same way."""
    p = json.load(open(os.path.join(a.dir, a.name + '.prog.json')), object_hook=None)
    p = tuplify(p)
    meta0 = json.load(open(os.path.join(a.dir, a.name + '.json')))
    res0 = results_for(a.dir, a.name, a.runner)
    cls0, _ = classify(meta0, res0)
    if cls0 in ('agree', 'skip'):
        print('the program agrees on', a.runner)
        return
    sig0 = signature(cls0, res0)
    d = os.path.join(a.dir, 'shrink')
    os.makedirs(d, exist_ok=True)
    name = a.name + '_min'
    tries = [0]

    def still(cand):
        tries[0] += 1
        cand = dict(cand, name=name)
        res = run_oracle(description(cand), os.path.join(d, name + '.desc.txt'))[name]
        if 'error' in res or res['spec']['outcome'] not in ('norm', 'ret') or res['unwind']['outcome'] not in ('norm', 'ret'):
            return False
        if len(res['spec']['trace']) > NOUT - 1:
            return False
        meta = write_prog(d, cand, res)
        r = results_for(d, name, a.runner, run=True)
        c, _ = classify(meta, r)
        return signature(c, r) == sig0

    def get(p, slot):
        return p['main'] if slot[0] == 'main' else p['fns'][slot[1]][3]

    def put(p, slot, body):
        cand = dict(p)
        if slot[0] == 'main':
            cand['main'] = body
        else:
            fns = list(cand['fns'])
            f = fns[slot[1]]
            fns[slot[1]] = (f[0], f[1], f[2], body)
            cand['fns'] = fns
        return cand

    def minimal_ret(f):
        shape = f[1]
        e = ('none',) if shape == 'opt' else ('lit', 0)
        return seq([('set', 6, ('none',)), ('set', 7, ('some', ('lit', 0))), ('ret', e)])

    changed = True
    while changed and tries[0] < a.max_tries:
        changed = False
        slots = [('fn', i) for i in range(len(p['fns']))] + [('main',)]
        for slot in slots:
            if slot[0] == 'fn' and get(p, slot) != minimal_ret(p['fns'][slot[1]]):
                cand = put(p, slot, minimal_ret(p['fns'][slot[1]]))
                if still(cand):
                    p, changed = cand, True
                    continue
            progress = True
            while progress and tries[0] < a.max_tries:
                progress = False
                for cand_body in subterms_s(get(p, slot)):
                    if tries[0] >= a.max_tries:
                        break
                    cand = put(p, slot, cand_body)
                    if still(cand):
                        p, changed, progress = cand, True, True
                        break
    p = dict(p, name=name)
    res = run_oracle(description(p), os.path.join(d, name + '.desc.txt'))[name]
    write_prog(d, p, res)
    print('tries:', tries[0])
    print('minimal description:')
    print('\n'.join(description(p)))
    print('expected (spec):', res['spec']['trace'], ' unwind:', res['unwind']['trace'])
    print('runner result:', results_for(d, name, a.runner, run=True))
    print('files:', os.path.join(d, name + '.*.slang'))


def signature(c, res):
    if c == 'error':
        return ('error', re.sub(r'\d+', '#', res.get('msg', ''))[:60])
    return (c,)


def results_for(d, n, runner, run=False):
    rpath = os.path.join(d, 'results.json')
    if not run and os.path.exists(rpath):
        r = json.load(open(rpath)).get(n, {}).get(runner)
        if r:
            return r
    return one_st(d, n, runner) if '-' in runner else LOCAL[runner](d, n)


def tuplify(x):
    if isinstance(x, list):
        return tuple(tuplify(y) for y in x)
    if isinstance(x, dict):
        return {k: (tuplify(v) if k in ('fns', 'main') else v) for k, v in x.items()}
    return x


# ============================================================== report

def cmd_report(a):
    res = json.load(open(os.path.join(a.dir, 'results.json')))
    names = sorted(res)
    tot = collections.defaultdict(collections.Counter)
    details = collections.defaultdict(list)
    for n in names:
        meta = json.load(open(os.path.join(a.dir, n + '.json')))
        for r, rr in res[n].items():
            c, msg = classify(meta, rr)
            tot[r][c] += 1
            if c not in ('agree', 'skip', 'compiled'):
                details[(r, c)].append((n, msg))
    print('== %s: %d programs' % (a.dir, len(names)))
    for r in sorted(tot):
        print('  %-10s %s' % (r, dict(tot[r])))
    print('== disagreements and errors')
    for (r, c), items in sorted(details.items()):
        msgs = collections.Counter(re.sub(r'\d+', '#', m)[:150] for _, m in items)
        print('  [%s] %s: %d' % (r, c, len(items)))
        for m, k in msgs.most_common(5):
            ex = [n for n, mm in items if re.sub(r'\d+', '#', mm)[:150] == m][:3]
            print('     %3d x %s   e.g. %s' % (k, m, ' '.join(ex)))


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd', required=True)
    g = sp.add_parser('gen')
    g.add_argument('dir')
    g.add_argument('--seed', type=int, default=1)
    g.add_argument('--count', type=int, default=30)
    g.add_argument('--allow', default='')
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=4)
    r.add_argument('--runners', default='slangi,exe,st,metal,hlsl,glsl,spirv,wgsl')
    r.add_argument('--fresh', action='store_true')
    s = sp.add_parser('shrink')
    s.add_argument('dir')
    s.add_argument('name')
    s.add_argument('runner')
    s.add_argument('--max-tries', type=int, default=400)
    rp = sp.add_parser('report')
    rp.add_argument('dir')
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'shrink': cmd_shrink, 'report': cmd_report}[a.cmd](a)


if __name__ == '__main__':
    main()

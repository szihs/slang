#!/usr/bin/env python3
"""Differential harness for initialization, enumerations and bit fields.

Every generated program has a description (the input language of `init-oracle`, see
formal/Slang/Init/Oracle.lean) and is rendered as Slang in four forms:

  NAME.main.slang   `void main()` printing through `emit`            -> slangi
  NAME.exe.slang    `export __extern_cpp int main()`                 -> slangc -target exe, run
  NAME.comp.slang   compute shader, inputs read from a buffer        -> slang-test cpu/llvm/vk,
                                                                        Metal (mtlrun), compile-only
                                                                        hlsl+dxc, glsl+glslang,
                                                                        spirv (validated), wgsl
  NAME.compc.slang  compute shader, the same inputs as literals      -> slang-test cpu/llvm/vk

All print 32-bit words; `init-oracle` gives the values (64-bit values are two words, low first).
A value the documents leave undefined (`U`, reading a member nothing initialized) is never
compared.

Usage (from the repository root, `python3 -I formal/tools/init_diff.py ...`):
  gen    DIR --seed S --count N [--families bf,enum,init]
  run    DIR [--jobs 4] [--runners slangi,exe,st,metal,hlsl,glsl,spirv,wgsl]
  shrink DIR NAME RUNNER   (bit-field family; RUNNER is slangi, exe, metal or st-cpu etc.)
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
import sys
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.join(REPO, 'build', 'Debug', 'bin')
LIB = os.path.join(REPO, 'build', 'Debug', 'lib')
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'init-oracle')
TESTDIR = os.path.join(REPO, 'tests', 'lean-verify-init')
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'init')
MTLRUN = os.path.join(SCRATCH, 'bin', 'mtlrun')
ENV = dict(os.environ, DYLD_LIBRARY_PATH=LIB, LD_LIBRARY_PATH=LIB)
M32 = (1 << 32) - 1

TYPES = {  # name -> (bits, signed)
    'uint8_t': (8, False), 'int8_t': (8, True), 'uint16_t': (16, False), 'int16_t': (16, True),
    'uint': (32, False), 'int': (32, True), 'uint64_t': (64, False), 'int64_t': (64, True),
}


def lit(v, ty):
    """A Slang literal of value `v` converted to `ty`."""
    bits, signed = TYPES[ty]
    if bits == 64:
        if v < 0:
            return '%s(%dll)' % (ty, v) if v > -(1 << 63) else '%s(0x8000000000000000ull)' % ty
        return '%s(%dull)' % (ty, v)
    return '%s(%d)' % (ty, v)


class Prog:
    """A program under construction: declarations, body (with @IN(k)@ inputs), outputs."""

    def __init__(self, name, kind):
        self.name, self.kind = name, kind
        self.spec = ['prog ' + name, 'kind ' + kind]
        self.decls = []
        self.body = []          # lines; '@IN(k)@' is input k (an int)
        self.body_slangi = None  # an alternative body for slangi (no switch)
        self.inputs = []
        self.widths = []        # per oracle value: 32 or 64
        self.nout = 0           # number of output words
        self.features = set()

    def inp(self, v):
        """A 32-bit input word with value v (an int32); returns the placeholder."""
        v = ((v + (1 << 31)) & M32) - (1 << 31)
        self.inputs.append(v)
        return '@IN(%d)@' % (len(self.inputs) - 1)

    def val_of(self, v, ty, use_input=True):
        """An expression of type `ty` whose value is `v` reduced to `ty`."""
        bits, _ = TYPES[ty]
        if not use_input:
            return lit(v, ty)
        if bits <= 32:
            return '%s(%s)' % (ty, self.inp(v))
        u = v & ((1 << 64) - 1)
        hi = self.inp(u >> 32)
        lo = self.inp(u & M32)
        return '%s(int64_t(%s) * 4294967296ll + int64_t(uint(%s)))' % (ty, hi, lo)

    def out(self, expr, ty):
        """Emit the value of `expr` (of integer type `ty`) as one or two words."""
        bits, signed = TYPES[ty]
        lines = []
        if bits <= 32:
            e = 'uint(int(%s))' % expr if signed else 'uint(%s)' % expr
            lines.append('@OUT(%d, %s)@' % (self.nout, e))
            self.nout += 1
            self.widths.append(32)
        else:
            lines.append('@OUT(%d, uint(uint64_t(%s)))@' % (self.nout, expr))
            lines.append('@OUT(%d, uint(uint64_t(%s) / 4294967296ull))@' % (self.nout + 1, expr))
            self.nout += 2
            self.widths.append(64)
        return lines


# ============================================================== bit fields

def gen_bf(rng, name):
    p = Prog(name, 'bf')
    nm = rng.randint(1, 6)
    members = []
    for i in range(nm):
        if rng.random() < 0.8:
            ty = rng.choice(list(TYPES))
            bits = TYPES[ty][0]
            w = rng.choice([1, 2, 3, bits, bits - 1, rng.randint(1, bits), rng.randint(1, bits)])
            members.append(('b', ty, w))
        else:
            members.append(('p', rng.choice(['int', 'uint']), 0))
    fields = []
    for i, (k, ty, w) in enumerate(members):
        bits, signed = TYPES[ty]
        if k == 'b':
            fields.append('    %s f%d : %d;' % (ty, i, w))
            p.spec.append('m b %d %s %d' % (bits, 's' if signed else 'u', w))
        else:
            fields.append('    %s f%d;' % (ty, i))
            p.spec.append('m p %d %s' % (bits, 's' if signed else 'u'))
    p.decls.append('struct S\n{\n%s\n};' % '\n'.join(fields))
    p.decls.append('[noinline] S passThrough(S x) { return x; }')
    used = sorted({ty for _, ty, _ in members})
    for ty in used:
        p.decls.append('void addTo(inout %s x, int d) { x = %s(x + d); }' % (ty, ty))
    plains = [i for i, m in enumerate(members) if m[0] == 'p']

    def rand_value(ty, w):
        bits, signed = TYPES[ty]
        choices = [rng.randint(0, (1 << w) - 1), (1 << w), (1 << w) + rng.randint(0, 5), -1,
                   -rng.randint(1, 1 << min(w, 31)), (1 << (w - 1)) if w > 0 else 0,
                   rng.randint(-(1 << (bits - 1)), (1 << (bits - 1)) - 1)]
        return rng.choice(choices)

    def read(i):
        p.spec.append('read %d' % i)
        return p.out('s.f%d' % i, members[i][1])

    if plains and rng.random() < 0.4:
        vals = [rng.randint(-100, 100) for _ in plains[:rng.randint(1, len(plains))]]
        p.spec.append('init list ' + ' '.join(map(str, vals)))
        p.body.append('S s = { %s };' % ', '.join(p.inp(v) for v in vals))
        p.features.add('init-list')
    else:
        p.spec.append('init zero')
        p.body.append('S s = {};')
        p.features.add('init-empty')
    for _ in range(rng.randint(2, 10)):
        i = rng.randrange(nm)
        k, ty, w = members[i]
        op = rng.choice(['set', 'set', 'set', 'add', 'inc', 'dec', 'inout', 'read', 'copy', 'save', 'arr'])
        if op == 'set':
            v = rand_value(ty, w if k == 'b' else 32)
            p.spec.append('op set %d %d' % (i, v))
            p.body.append('s.f%d = %s;' % (i, p.val_of(v, ty)))
        elif op == 'add':
            v = rng.randint(-9, 9)
            p.spec.append('op add %d %d' % (i, v))
            p.body.append('s.f%d += %s;' % (i, p.val_of(v, ty)))
        elif op in ('inc', 'dec'):
            p.spec.append('op %s %d' % (op, i))
            p.body.append('s.f%d%s;' % (i, '++' if op == 'inc' else '--'))
        elif op == 'inout':
            v = rng.randint(-9, 9)
            p.spec.append('op inout %d %d' % (i, v))
            p.body.append('addTo(s.f%d, %s);' % (i, p.inp(v)))
        elif op == 'read':
            p.body += read(i)
        elif op == 'copy':
            p.spec.append('op copy')
            p.body.append('s = passThrough(s);')
        elif op == 'save':
            p.spec.append('op save')
            p.body.append('{ S saved = s;')
            j = rng.randrange(nm)
            v = rand_value(members[j][1], members[j][2] if members[j][0] == 'b' else 32)
            p.spec.append('op set %d %d' % (j, v))
            p.body.append('s.f%d = %s;' % (j, p.val_of(v, members[j][1])))
            p.spec.append('op restore')
            p.body.append('s = saved; }')
        elif op == 'arr':
            p.spec.append('op copy')
            p.body.append('{ S arr[2]; arr[0] = s; arr[1] = s; s = arr[%s & 1]; }' % p.inp(rng.randint(0, 9)))
        p.features.add('op-' + op)
    for i in range(nm):
        p.body += read(i)
    p.spec.append('size')
    p.body += p.out('sizeof(S)', 'int')
    groups = bf_groups(members)
    if len(groups) == 1 and not plains and sum(w for _, _, w in members) > 0:
        ub = groups[0]
        uty = {8: 'uint8_t', 16: 'uint16_t', 32: 'uint', 64: 'uint64_t'}[ub]
        p.spec.append('raw 0')
        p.body += p.out('bit_cast<%s>(s)' % uty, uty)
        p.features.add('raw')
    p.features.update('bf-%s' % ty for k, ty, w in members if k == 'b')
    return p


def bf_groups(members):
    """Backing widths, the same rule as Slang/Init/BitField.lean (used only to decide `raw`)."""
    groups, bw, tw, cur = [], 0, 0, 0
    for k, ty, w in members:
        bits = TYPES[ty][0]
        if k == 'p':
            if cur:
                groups.append(bw)
            bw = tw = cur = 0
            continue
        if w == 0 and cur:
            groups.append(bw)
            bw = tw = cur = 0
        if tw + w > max(bits, bw) and cur:
            groups.append(bw)
            bw = tw = cur = 0
        elif tw + w > max(bits, bw):
            bw = tw = 0
        bw, tw, cur = max(bits, bw), tw + w, cur + 1
    if cur:
        groups.append(bw)
    return groups


# ============================================================== enums

def gen_enum(rng, name):
    p = Prog(name, 'enum')
    tag = rng.choice([None, 'int', 'uint', 'int8_t', 'uint8_t', 'int16_t', 'uint16_t', 'int64_t', 'uint64_t'])
    ty = tag or 'int'
    bits, signed = TYPES[ty]
    flags = rng.random() < 0.3
    p.spec += ['tag %d %s' % (bits, 's' if signed else 'u'), 'flags %d' % int(flags)]
    n = rng.randint(2, 7)
    lo, hi = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if signed else (0, (1 << bits) - 1)
    cases, decl = [], []
    for i in range(n):
        if rng.random() < 0.4:
            v = rng.choice([0, 1, rng.randint(-5, 20), hi, hi - 1, lo, rng.randint(lo, hi), 1 << (bits - 2)])
            if not signed and v < 0:
                v = rng.randint(0, 20)
            if rng.random() < 0.15 and i > 0:
                decl.append('    C%d = C%d' % (i, rng.randrange(i)))
                cases.append(('ref', decl[-1].split('= C')[1]))
                p.features.add('case-ref')
            else:
                decl.append('    C%d = %s' % (i, enum_lit(v, bits, signed)))
                cases.append(('v', v))
        else:
            decl.append('    C%d' % i)
            cases.append(('_', None))
    # A case defined as another case: resolve its value in Python using the spec rule (the
    # oracle receives plain values; both rules give the referenced case's value).
    vals_spec = []
    resolved = []
    for k, v in cases:
        if k == 'ref':
            resolved.append(('v', None, int(v)))
        else:
            resolved.append((k, v, None))
    p.decls.append('%senum E%s\n{\n%s\n};' % ('[Flags]\n' if flags else '', (' : ' + tag) if tag else '',
                                              ',\n'.join(decl)))
    # Oracle lines: case references need the referenced value, which depends on the rule; we
    # emit `case ref j` and let Python expand it per rule below.
    p.enum_cases = resolved
    p.enum_meta = (bits, signed, flags)
    sw_body = []
    body_slangi = []

    def both(lines):
        p.body.extend(lines)
        body_slangi.extend(lines)

    for i in range(n):
        p.spec.append('val %d' % i)
        both(p.out('%s(E.C%d)' % (ty, i), ty))
    # casts of integers to the enum and back
    for _ in range(rng.randint(1, 2)):
        v = rng.choice([rng.randint(-300, 300), hi + 1, lo - 1, rng.randint(lo, hi)])
        if bits == 64:
            v = rng.choice([v, rng.randint(-(1 << 63), (1 << 64) - 1)])
        p.spec.append('cast %d' % v)
        both(['{ E e = E(%s);' % p.val_of(v, ty)] + p.out('%s(e)' % ty, ty) + ['}'])
        p.features.add('cast')
    # switch on an enum value read from the input
    if rng.random() < 0.8:
        p.sw_inputs = []
        for t in (None, rng.randint(lo, hi) if bits <= 32 else rng.randint(-5, 50)):
            idx = rng.randrange(n)
            p.spec.append('sw %s' % ('@case%d' % idx if t is None else t))
            start = len(p.inputs)
            e = 'E(%s)' % p.val_of(0 if t is None else t, ty)
            p.sw_inputs.append((start, idx if t is None else None))
            both(['{ E e = %s; int r = -1;' % e, '@SWITCH@'] + p.out('r', 'int') + ['}'])
        p.features.add('switch')
    if n >= 2:
        i, j = rng.randrange(n), rng.randrange(n)
        p.spec.append('or %d %d' % (i, j))
        both(p.out('%s(E.C%d | E.C%d)' % (ty, i, j), ty))
        p.spec.append('eq %d %d' % (i, j))
        both(p.out('(E.C%d == E.C%d) ? 1 : 0' % (i, j), 'int'))
        p.features.add('or')
    p.body_slangi = body_slangi
    p.features.add('enum-' + (tag or 'default'))
    if flags:
        p.features.add('flags')
    return p


def enum_lit(v, bits, signed):
    if bits == 64:
        return ('%dll' % v) if signed else ('%dull' % v)
    if not signed and bits == 32:
        return '%du' % v
    return str(v)


def enum_values(p, rule):
    """Case values under `rule` ('spec' or 'impl') for case references (oracle helper)."""
    bits, signed, flags = p.enum_meta
    out = []
    prev = None
    for k, v, ref in p.enum_cases:
        if ref is not None:
            v = out[ref]
            k = 'v'
        if k == 'v':
            x = wrap(v, bits, signed)
            nxt = v
        else:
            if prev is None:
                x = 1 if flags else 0
            elif rule == 'spec':
                x = wrap(prev * 2 if flags else prev + 1, bits, signed)
            else:
                x = prev_impl_next
            nxt = x
        out.append(x)
        # implicit next per compiler rule
        if flags:
            if nxt == 0:
                prev_impl_next = 1
            else:
                s = (nxt * 2) % (1 << bits)
                prev_impl_next = 1 if s == 0 else wrap(s, bits, signed)
        else:
            prev_impl_next = wrap(wrap(nxt, bits, signed) + 1, bits, signed)
        prev = x
    return out


def wrap(v, bits, signed):
    v &= (1 << bits) - 1
    if signed and v >= 1 << (bits - 1):
        v -= 1 << bits
    return v


def finish_enum(p):
    """Resolve case references, switch targets and the switch statement (needs the values)."""
    vals = enum_values(p, 'impl')
    bits, signed, flags = p.enum_meta
    ty = {(8, True): 'int8_t', (8, False): 'uint8_t', (16, True): 'int16_t', (16, False): 'uint16_t',
          (32, True): 'int', (32, False): 'uint', (64, True): 'int64_t', (64, False): 'uint64_t'}[(bits, signed)]
    spec = []
    for l in p.spec:
        if l.startswith('kind'):
            spec.append(l)
            continue
        spec.append(l)
    # case lines: the oracle wants plain values or `_`; a reference becomes the referenced value
    # under each rule. The two rules only differ for implicit values, and a reference copies a
    # value, so we pass the impl value and note when spec and impl differ for it.
    caselines = []
    svals = enum_values(p, 'spec')
    for idx, (k, v, ref) in enumerate(p.enum_cases):
        if ref is not None:
            caselines.append('case %d' % vals[ref])
            if svals[ref] != vals[ref]:
                p.features.add('ref-to-differing-case')
        elif k == 'v':
            caselines.append('case %d' % v)
        else:
            caselines.append('case _')
    ins = spec.index('flags %d' % int(flags)) + 1
    spec[ins:ins] = caselines
    # switch targets: a target that names a case gets that case's value (compiler rule)
    out = []
    for l in spec:
        m = re.match(r'sw @case(\d+)$', l)
        if m:
            out.append('sw %d' % vals[int(m.group(1))])
        else:
            out.append(l)
    for start, idx in getattr(p, 'sw_inputs', []):
        if idx is None:
            continue
        u = vals[idx] & ((1 << 64) - 1)
        s32 = lambda x: ((x + (1 << 31)) & M32) - (1 << 31)
        if bits <= 32:
            p.inputs[start] = s32(u & M32)
        else:
            p.inputs[start], p.inputs[start + 1] = s32(u >> 32), s32(u & M32)
    p.spec = out
    # the switch over distinct values (first case of each value), with its slangi twin
    seen, labels = set(), []
    for i, v in enumerate(vals):
        if v not in seen:
            seen.add(v)
            labels.append(i)
    sw = 'switch (e) { %s default: r = -1; break; }' % ' '.join('case E.C%d: r = %d; break;' % (i, i) for i in labels)
    chain = ' else '.join('if (e == E.C%d) r = %d;' % (i, i) for i in labels)
    p.body = [l.replace('@SWITCH@', sw) for l in p.body]
    p.body_slangi = [l.replace('@SWITCH@', chain) for l in p.body_slangi]


# ============================================================== initialization

class STy:
    """A type of the init family: int, intN, T[N] or a struct."""

    def __init__(self, k, n=0, elem=None, sdef=None):
        self.k, self.n, self.elem, self.sdef = k, n, elem, sdef

    def name(self):
        if self.k == 'int':
            return 'int'
        if self.k == 'vec':
            return 'int%d' % self.n
        if self.k == 'struct':
            return self.sdef['name']
        return '%s[%d]' % (self.elem.name(), self.n)

    def decl(self, var, unsized=False):
        """C-style declaration `T var[N]`."""
        t, dims = self, ''
        while t.k == 'arr':
            dims += '[%s]' % ('' if unsized and not dims else t.n)
            t = t.elem
        return '%s %s%s' % (t.name(), var, dims)

    def leaves(self, path):
        """(access expression) per int leaf."""
        if self.k == 'int':
            return [path]
        if self.k == 'vec':
            return ['%s.%s' % (path, 'xyzw'[i]) for i in range(self.n)]
        if self.k == 'arr':
            r = []
            for i in range(self.n):
                r += self.elem.leaves('%s[%d]' % (path, i))
            return r
        r = []
        for fname, ft, _ in self.sdef['fields']:
            r += ft.leaves('%s.%s' % (path, fname))
        return r

    def count(self):
        return len(self.leaves('x'))


def gen_init(rng, name):
    p = Prog(name, 'init')
    structs = []

    def rand_ty(depth, allow_struct=True):
        r = rng.random()
        if r < 0.45:
            return STy('int')
        if r < 0.65:
            return STy('vec', rng.randint(2, 4))
        if r < 0.8 or not structs or not allow_struct:
            et = STy('int') if rng.random() < 0.6 or depth > 1 else STy('vec', 2)
            return STy('arr', rng.randint(1, 3), et)
        s = STy('struct', sdef=rng.choice(structs))
        if rng.random() < 0.3 and depth == 0:
            return STy('arr', 2, s)
        return s

    def default_for(t):
        if t.k == 'int':
            return [rng.randint(-50, 50)]
        if t.k == 'vec':
            return [rng.randint(-50, 50) for _ in range(t.n)]
        if t.k == 'arr' and t.elem.k == 'int':
            return [rng.randint(-50, 50) for _ in range(t.n)]
        return None

    def default_src(t, d):
        if t.k == 'int':
            return str(d[0])
        if t.k == 'vec':
            return 'int%d(%s)' % (t.n, ', '.join(map(str, d)))
        return '{ %s }' % ', '.join(map(str, d))

    nstruct = rng.randint(1, 3)
    user_ctor = rng.random() < 0.2
    for si in range(nstruct):
        sdef = {'name': 'S%d' % si, 'fields': [], 'ctor': []}
        nf = rng.randint(1, 4)
        last = si == nstruct - 1
        is_uc = user_ctor and last
        lines = []
        for fi in range(nf):
            ft = STy('int') if is_uc else rand_ty(0)
            d = default_for(ft) if rng.random() < 0.45 else None
            sdef['fields'].append(('m%d' % fi, ft, d))
            if d is not None:
                lines.append('    %s = %s;' % (ft.decl('m%d' % fi), default_src(ft, d)))
            else:
                lines.append('    %s;' % ft.decl('m%d' % fi))
        if is_uc:
            body = []
            for fi in range(nf):
                r = rng.random()
                if r < 0.4:
                    k = rng.randint(-5, 5)
                    sdef['ctor'].append('%d x %d' % (fi, k))
                    body.append('m%d = x + %d;' % (fi, k))
                elif r < 0.7:
                    j = rng.randrange(nf)
                    k = rng.randint(-5, 5)
                    sdef['ctor'].append('%d f %d %d' % (fi, j, k))
                    body.append('m%d = m%d + %d;' % (fi, j, k))
            lines.append('    __init(int x) { %s }' % ' '.join(body))
            p.features.add('user-ctor')
        p.decls.append('struct %s\n{\n%s\n};' % (sdef['name'], '\n'.join(lines)))
        p.spec.append('struct ' + sdef['name'])
        for fname, ft, d in sdef['fields']:
            p.spec.append('f %s%s' % (spec_ty(ft), '' if d is None else ' d ' + ' '.join(map(str, d))))
        if is_uc:
            p.spec.append('u')
        for c in sdef['ctor']:
            p.spec.append('c ' + c)
        p.spec.append('end')
        structs.append(sdef)

    top = STy('struct', sdef=structs[-1])
    if not user_ctor and rng.random() < 0.3:
        top = STy('arr', rng.randint(1, 3), top if rng.random() < 0.6 else rand_ty(1))
        p.features.add('top-array')
    via = rng.choice(['local', 'local', 'local', 'static', 'out', 'ret', 'defparam'])
    if user_ctor:
        form = rng.choice(['ctor', 'list1', 'ctor'])
    else:
        form = rng.choice(['list', 'list', 'list', 'flat', 'empty', 'ctor', 'none'])
        if top.k != 'struct' and form == 'ctor':
            form = 'list'
        if form == 'none' and via not in ('local', 'static'):
            form = 'empty'
    use_in = via in ('local', 'out', 'ret')   # static and default-parameter initializers stay literal
    unsized = False

    def val(v):
        return p.inp(v) if use_in else str(v)

    def rand_list(t, depth, braced):
        """An initializer list for `t`: (spec tokens, Slang text). Partial lists sometimes."""
        if t.k == 'int':
            v = rng.randint(-99, 99)
            return [str(v)], val(v)
        if t.k == 'vec' or t.k == 'arr' or t.k == 'struct':
            subs = (
                [STy('int')] * t.n if t.k == 'vec' else
                [t.elem] * t.n if t.k == 'arr' else
                [ft for _, ft, _ in t.sdef['fields']]
            )
            k = len(subs)
            if rng.random() < 0.35:
                k = rng.randint(0, len(subs))
            toks, srcs = [], []
            for st in subs[:k]:
                if st.k == 'int':
                    a, b = rand_list(st, depth + 1, False)
                else:
                    nb = rng.random() < 0.7
                    a, b = rand_list(st, depth + 1, nb)
                    if not nb:
                        # brace elision: the sub-aggregate is read flat, so it must be complete
                        # unless it is the last item
                        a, b = full_flat(st)
                toks += a
                srcs.append(b)
            if braced:
                return ['{'] + toks + ['}'], '{ %s }' % ', '.join(srcs)
            return toks, ', '.join(srcs)

    def full_flat(t):
        toks, srcs = [], []
        for _ in range(t.count()):
            v = rng.randint(-99, 99)
            toks.append(str(v))
            srcs.append(val(v))
        return toks, ', '.join(srcs)

    if form == 'list':
        if top.k == 'arr' and top.elem.k == 'int' and rng.random() < 0.4:
            vs = [rng.randint(-99, 99) for _ in range(top.n)]
            toks = ['{'] + [str(v) for v in vs] + ['}']
            src = '{ %s }' % ', '.join(val(v) for v in vs)
            unsized = via in ('local', 'static')
        else:
            toks, src = rand_list(top, 0, True)
        init_src = ' = ' + src
        spec_form = 'list ' + ' '.join(toks)
        p.features.add('init-list')
    elif form == 'flat':
        n = top.count()
        k = rng.randint(1, n)
        toks, srcs = [], []
        for _ in range(k):
            v = rng.randint(-99, 99)
            toks.append(str(v))
            srcs.append(val(v))
        init_src = ' = { %s }' % ', '.join(srcs)
        spec_form = 'list { %s }' % ' '.join(toks)
        p.features.add('init-flat' if k == n else 'init-flat-partial')
    elif form == 'empty':
        init_src = ' = {}'
        spec_form = 'empty'
        p.features.add('init-empty')
    elif form == 'none':
        init_src = ''
        spec_form = 'none'
        p.features.add('init-none')
    elif form == 'list1':
        x = rng.randint(-20, 20)
        init_src = ' = { %s }' % val(x)
        spec_form = 'list { %d }' % x
        p.features.add('user-ctor-list')
    else:  # ctor
        if user_ctor:
            x = rng.randint(-20, 20)
            init_src = ' = %s(%s)' % (top.name(), val(x))
            spec_form = 'ctor %d' % x
        else:
            toks, src = ctor_args(rng, top, val)
            init_src = ' = ' + src
            spec_form = 'ctor ' + ' '.join(toks)
            p.features.add('synth-ctor')
    if unsized:
        # infer the element count from the list (spec types-array.md:87-92)
        p.features.add('unsized-array')
    tname = spec_ty(top)
    p.spec.append('var %s %s' % (tname, spec_form))
    leaves = top.leaves('v')
    if unsized:
        # the oracle checks the inferred count by reading every leaf of the declared size
        pass
    p.features.add('via-' + via)
    decl = top.decl('v', unsized)
    if via == 'local':
        p.body.append(decl + init_src + ';')
    elif via == 'static':
        p.decls.append('static ' + decl + init_src + ';')
    elif via == 'out':
        p.decls.append('[noinline] void make(out %s, %s)\n{\n    %s%s;\n    o = t;\n}' %
                       (top.decl('o'), 'int unused', top.decl('t'), init_src.replace('@IN(', '@INF(')))
        p.body.append(top.decl('v') + ';')
        p.body.append('make(v, 0);')
    elif via == 'ret':
        p.decls.append('typealias TopT = %s;' % top_alias(top))
        p.decls.append('[noinline] TopT make(int unused)\n{\n    %s%s;\n    return t;\n}' %
                       (top.decl('t'), init_src.replace('@IN(', '@INF(')))
        p.body.append('TopT v = make(0);')
    else:  # defparam
        p.decls.append('typealias TopT = %s;' % top_alias(top))
        if init_src:
            p.decls.append('[noinline] TopT pass(TopT o%s) { return o; }' % init_src)
        else:
            p.decls.append('[noinline] TopT pass(TopT o = {}) { return o; }')
            p.spec[-1] = 'var %s empty' % tname
        p.body.append('TopT v = pass();')
    # modify a leaf or two after initialization
    for _ in range(rng.randint(0, 2)):
        li = rng.randrange(len(leaves))
        d = rng.randint(-9, 9)
        p.spec.append('op add %d %d' % (li, d))
        p.body.append('%s += %s;' % (leaves[li], p.inp(d)))
    for e in leaves:
        p.body += p.out(e, 'int')
        p.widths[-1] = 32
    return p


def top_alias(t):
    if t.k == 'arr':
        return '%s[%d]' % (top_alias(t.elem), t.n)
    return t.name()


def spec_ty(t):
    if t.k == 'arr':
        # `T[N][M]` in the oracle is N arrays of M
        dims, x = [], t
        while x.k == 'arr':
            dims.append(x.n)
            x = x.elem
        return x.name() + ''.join('[%d]' % d for d in dims)
    return t.name()


def ctor_args(rng, t, val):
    """A synthesized-constructor call with some trailing members left out. Arrays are never
    passed (no array argument syntax), so the arguments stop before the first array member."""
    fields = t.sdef['fields']
    maxk = 0
    for _, ft, _ in fields:
        if ft.k == 'arr':
            break
        maxk += 1
    k = rng.randint(0, maxk)
    toks, srcs = [], []
    for _, ft, _ in fields[:k]:
        if ft.k == 'int':
            v = rng.randint(-99, 99)
            toks.append('{ %d }' % v)
            srcs.append(val(v))
        elif ft.k == 'vec':
            vs = [rng.randint(-99, 99) for _ in range(ft.n)]
            toks.append('{ %s }' % ' '.join(map(str, vs)))
            srcs.append('int%d(%s)' % (ft.n, ', '.join(val(v) for v in vs)))
        else:
            a, b = ctor_args(rng, ft, val)
            toks.append('{ %s }' % ' '.join(a))
            srcs.append(b)
    return toks, '%s(%s)' % (t.name(), ', '.join(srcs))


# ============================================================== rendering

PRELUDE_PRINT = '[noinline] void emit(uint v) { printf("%d\\n", int(v)); }'


def render(p, form):
    """Render program `p` in `form` (main, exe, comp, compc)."""
    body = p.body_slangi if (form == 'main' and p.body_slangi is not None) else p.body
    n = len(p.inputs)
    out = []
    if form in ('comp', 'compc'):
        for t in ('cpu', 'llvm', 'vk'):
            out.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type' % t)
        out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=inBuf' %
                   ' '.join(str(v & M32) for v in (p.inputs or [0])))
        out.append('RWStructuredBuffer<uint> inBuf;')
        out.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outBuf' % ' '.join(['0'] * max(p.nout, 1)))
        out.append('RWStructuredBuffer<uint> outBuf;')
        if form == 'comp':
            out.append('int inp(int k) { return int(inBuf[k]); }')
    else:
        out.append(PRELUDE_PRINT)
        vals = ', '.join(str(v) for v in (p.inputs or [0]))
        out.append('[noinline] int inp(int k) { int a[%d] = { %s }; return a[k]; }' % (max(n, 1), vals))
    decls = '\n'.join(p.decls)
    out.append(subst(decls, form, p))
    if form in ('comp', 'compc'):
        out.append('[numthreads(1, 1, 1)]\nvoid computeMain()\n{')
    elif form == 'exe':
        out.append('export __extern_cpp int main()\n{')
    else:
        out.append('void main()\n{')
    for l in body:
        out.append('    ' + subst(l, form, p))
    if form == 'exe':
        out.append('    return 0;')
    out.append('}')
    return '\n'.join(out) + '\n'


def subst(text, form, p):
    def rin(m):
        k = int(m.group(1))
        if form == 'compc':
            return '(%d)' % p.inputs[k]
        return 'inp(%d)' % k

    def rinf(m):
        k = int(m.group(1))
        if form == 'compc':
            return '(%d)' % p.inputs[k]
        return 'inp(%d)' % k

    text = re.sub(r'@IN\((\d+)\)@', rin, text)
    text = re.sub(r'@INF\((\d+)\)@', rinf, text)
    if form in ('comp', 'compc'):
        text = re.sub(r'@OUT\((\d+), (.*)\)@$', lambda m: 'outBuf[%s] = %s;' % (m.group(1), m.group(2)), text)
    else:
        text = re.sub(r'@OUT\((\d+), (.*)\)@$', lambda m: 'emit(%s);' % m.group(2), text)
    return text


def expected_words(values, widths):
    """Words from oracle values; None for an undefined value."""
    words = []
    for v, w in zip(values, widths):
        if v == 'U':
            words += [None] * (w // 32)
            continue
        x = int(v)
        if w == 32:
            words.append(x & M32)
        else:
            u = x & ((1 << 64) - 1)
            words += [u & M32, u >> 32]
    return words


def checks(words):
    out = ['// CHECK: type: uint32_t']
    for w in words:
        out.append('// CHECK-NEXT: {{^[0-9]+$}}' if w is None else '// CHECK-NEXT: {{^}}%d{{$}}' % w)
    return '\n'.join(out) + '\n'


# ============================================================== gen

GENS = {'bf': gen_bf, 'enum': gen_enum, 'init': gen_init}


def cmd_gen(a):
    os.makedirs(a.dir, exist_ok=True)
    rng = random.Random(a.seed)
    fams = a.families.split(',')
    progs = []
    for i in range(a.count):
        fam = fams[i % len(fams)]
        p = GENS[fam](rng, '%s_s%d_%03d' % (fam, a.seed, i))
        if fam == 'enum':
            finish_enum(p)
        progs.append(p)
    spec_path = os.path.join(a.dir, 'specs.txt')
    with open(spec_path, 'w') as f:
        for p in progs:
            f.write('\n'.join(p.spec) + '\n')
    oracle = subprocess.run([ORACLE, spec_path], capture_output=True, text=True, check=True).stdout
    res = {}
    for line in oracle.splitlines():
        ws = line.split()
        res[ws[0]] = ws[1:]
    for p in progs:
        meta = {'name': p.name, 'kind': p.kind, 'spec': p.spec, 'inputs': p.inputs, 'nout': p.nout,
                'widths': p.widths, 'features': sorted(p.features)}
        if p.kind == 'enum':
            meta['expected'] = expected_words(res[p.name + '.impl'], p.widths)
            meta['expected_spec'] = expected_words(res[p.name + '.spec'], p.widths)
        else:
            if res.get(p.name) == ['ILLFORMED']:
                meta['illformed'] = True
                meta['expected'] = []
            else:
                meta['expected'] = expected_words(res[p.name], p.widths)
            if p.kind == 'bf':
                meta['layout'] = ' '.join(res.get(p.name + '.layout', []))
        assert meta.get('illformed') or len(meta['expected']) == p.nout, (p.name, len(meta['expected']), p.nout)
        for form in ('main', 'exe', 'comp', 'compc'):
            src = render(p, form)
            if form in ('comp', 'compc'):
                src += checks(meta['expected'])
            with open(os.path.join(a.dir, '%s.%s.slang' % (p.name, form)), 'w') as f:
                f.write(src)
        with open(os.path.join(a.dir, p.name + '.json'), 'w') as f:
            json.dump(meta, f)
    print('generated %d programs in %s' % (len(progs), a.dir))


# ============================================================== runners

def sh(cmd, timeout=180, env=ENV, cwd=None):
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout, env=env, cwd=cwd)
        return p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace'), time.time() - t0
    except subprocess.TimeoutExpired:
        return 'timeout', '', '', time.time() - t0


def first_error(text):
    for pat in (r'error\[E\d+\][^\n]*', r'error[^\n]*', r'Assertion[^\n]*', r'abort[^\n]*'):
        m = re.search(pat, text)
        if m:
            return m.group(0)[:220]
    return text.strip()[-200:]


def printed(text):
    return [int(x) & M32 for x in re.findall(r'^(-?\d+)\s*$', text, re.M)]


def r_slangi(d, n, env_extra=None):
    f = os.path.join(d, n + '.main.slang')
    env = dict(ENV, **(env_extra or {}))
    rc, out, err, t = sh([BIN + '/slangi', f], env=env)
    if rc != 0:
        return {'status': 'error', 'msg': 'slangi rc=%s %s' % (rc, first_error(err + out))}
    return {'status': 'ok', 'out': printed(out)}


def r_exe(d, n, env_extra=None):
    f = os.path.join(d, n + '.exe.slang')
    x = os.path.join(d, n + '.bin')
    env = dict(ENV, **(env_extra or {}))
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'exe', '-o', x], env=env, timeout=300)
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    rc, out, err, t = sh([x])
    os.remove(x)
    if rc != 0:
        return {'status': 'error', 'msg': 'run rc=%s %s' % (rc, (err + out)[-200:])}
    return {'status': 'ok', 'out': printed(out)}


def r_metal(d, n, env_extra=None):
    f = os.path.join(d, n + '.comp.slang')
    m = os.path.join(d, n + '.metal')
    env = dict(ENV, **(env_extra or {}))
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', 'metal', '-entry', 'computeMain', '-stage', 'compute',
                          '-o', m], env=env)
    if rc != 0:
        return {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    meta = json.load(open(os.path.join(d, n + '.json')))
    words = meta['inputs'] or [0]
    spec = os.path.join(d, n + '.spec')
    nout = max(meta['nout'], 1)
    with open(spec, 'w') as fh:
        fh.write('buf 0 %d %s\nbuf 1 %d %s\n' % (len(words), ' '.join(str(w) for w in words),
                                                 nout, ' '.join(['0'] * nout)))
    rc, out, err, t = sh([MTLRUN, m, 'computeMain', 'safe', spec], timeout=120)
    os.remove(spec)
    os.remove(m)
    if rc != 0:
        return {'status': 'error', 'msg': 'mtlrun rc=%s %s' % (rc, (err + out).strip()[:200])}
    m1 = re.search(r'^buffer\(1\):(.*)$', out, re.M)
    return {'status': 'ok', 'out': [int(x) & M32 for x in m1.group(1).split()] if m1 else []}


def r_compile(d, n, target, env_extra=None):
    f = os.path.join(d, n + '.comp.slang')
    ext = {'hlsl': 'hlsl', 'glsl': 'comp', 'spirv': 'spv', 'wgsl': 'wgsl'}[target]
    o = os.path.join(d, '%s.%s' % (n, ext))
    extra = ['-profile', 'cs_6_2'] if target == 'hlsl' else []
    env = dict(ENV, **(env_extra or {}))
    if target == 'spirv':
        env['SLANG_RUN_SPIRV_VALIDATION'] = '1'
    rc, out, err, t = sh([BIN + '/slangc', f, '-target', target, '-entry', 'computeMain', '-stage', 'compute',
                          '-o', o] + extra, env=env)
    if rc != 0:
        res = {'status': 'error', 'msg': 'slangc rc=%s %s' % (rc, first_error(err))}
    else:
        res = {'status': 'ok'}
        if target == 'hlsl':
            rc, out, err, t = sh(['dxc', '-T', 'cs_6_2', '-enable-16bit-types', '-E', 'computeMain', o,
                                  '-Fo', o + '.dxil'])
            if rc != 0:
                txt = err + out
                if 'Vector type' in txt and 'validation errors' in txt:
                    # dxc's own validator rejects a vector crossing a [noinline] call; the same
                    # hand-written HLSL fails too (probe/v2.hlsl in the report), so: third party
                    res = {'status': 'skip', 'msg': 'dxc validator: vector across [noinline] call (third party)'}
                else:
                    res = {'status': 'error', 'msg': 'dxc: ' + first_error(txt)}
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
}
ST_TARGETS = ['cpu', 'llvm', 'vk']


def actual_result(path):
    txt = open(path, errors='replace').read()
    if not txt.startswith('type:'):
        return {'status': 'error', 'msg': first_error(txt)}
    return {'status': 'ok', 'out': [int(x) & M32 for x in re.findall(r'^\s*(-?\d+)\s*$', txt, re.M)]}


def run_slang_test(d, names, sub, jobs):
    """Copy comp/compc forms into tests/lean-verify-init/SUB/, run slang-test once, collect."""
    td = os.path.join(TESTDIR, sub)
    os.makedirs(td, exist_ok=True)
    for n in names:
        for form in ('comp', 'compc'):
            shutil.copy(os.path.join(d, '%s.%s.slang' % (n, form)), os.path.join(td, '%s_%s.slang' % (n, form)))
    rel = os.path.relpath(td, REPO)
    rc, out, err, t = sh([BIN + '/slang-test', '-server-count', str(jobs), rel + '/'], timeout=7200, cwd=REPO)
    log = out + err
    with open(os.path.join(d, 'slang-test.%s.log' % sub), 'w') as fh:
        fh.write(log)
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


def one_st(d, n, key, extra_args=''):
    """Re-run one slang-test target alone (unambiguous log)."""
    pre, tg = key.split('-')
    form = 'comp' if pre == 'st' else 'compc'
    src = open(os.path.join(d, '%s.%s.slang' % (n, form))).read()
    lines = [l for l in src.splitlines() if not l.startswith('//TEST:')]
    lines.insert(0, '//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type%s' %
                 (tg, (' -compile-arg ' + extra_args) if extra_args else ''))
    td = os.path.join(TESTDIR, 'one_%d' % os.getpid())
    os.makedirs(td, exist_ok=True)
    f = os.path.join(td, '%s_%s.slang' % (n, form))
    with open(f, 'w') as fh:
        fh.write('\n'.join(lines) + '\n')
    rel = os.path.relpath(f, REPO)
    rc, out, err, t = sh([BIN + '/slang-test', rel], timeout=600, cwd=REPO)
    act = f + '.%s.actual.txt' % tg
    if re.search(r'^passed test', out + err, re.M):
        res = {'status': 'ok', 'out': 'expected'}
    elif os.path.exists(act):
        res = actual_result(act)
        if res['status'] == 'error':
            res['msg'] = first_error(out + err + open(act, errors='replace').read())
    elif re.search(r'ignored test', out + err):
        res = {'status': 'skip', 'msg': 'ignored'}
    else:
        res = {'status': 'error', 'msg': first_error(out + err)}
    shutil.rmtree(td)
    if os.path.isdir(TESTDIR) and not os.listdir(TESTDIR):
        os.rmdir(TESTDIR)
    return res


def classify(meta, res, runner):
    """agree / differ / error / skip (with the detail)."""
    if meta.get('illformed'):
        return 'illformed-model', ''
    if res['status'] == 'skip':
        return 'skip', res.get('msg', '')
    if res['status'] == 'error':
        return 'error', res.get('msg', '')
    if 'out' not in res:
        return 'compiled', ''
    got = res['out']
    if got == 'expected':
        return 'agree', ''
    exp = meta['expected']
    if len(got) != len(exp):
        return 'differ', 'printed %d words, expected %d' % (len(got), len(exp))
    bad = [i for i, (g, e) in enumerate(zip(got, exp)) if e is not None and g != e]
    if not bad:
        return 'agree', ''
    if meta['kind'] == 'enum' and all(got[i] == meta['expected_spec'][i] for i in bad):
        return 'differ-matches-spec', 'words %s' % bad
    return 'differ', 'words %s: got %s expected %s' % (bad[:4], [got[i] for i in bad[:4]], [exp[i] for i in bad[:4]])


def cmd_run(a):
    import concurrent.futures
    names = sorted(f[:-5] for f in os.listdir(a.dir) if f.endswith('.json') and not f.startswith('results'))
    runners = a.runners.split(',')
    results = collections.defaultdict(dict)
    local = [r for r in runners if r in LOCAL]
    if 'metal' in local and not os.path.exists(MTLRUN):
        os.makedirs(os.path.dirname(MTLRUN), exist_ok=True)
        subprocess.run(['clang', '-framework', 'Metal', '-framework', 'Foundation',
                        os.path.join(REPO, 'formal', 'tools', 'mtlrun.m'), '-o', MTLRUN], check=True)
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as ex:
        futs = {ex.submit(LOCAL[r], a.dir, n): (n, r) for n in names for r in local}
        for fut in concurrent.futures.as_completed(futs):
            n, r = futs[fut]
            results[n][r] = fut.result()
    if 'st' in runners:
        sub = 'b%d' % os.getpid()
        st = run_slang_test(a.dir, names, sub, a.jobs)
        for n, rs in st.items():
            results[n].update(rs)
        # re-run every non-agreeing slang-test result alone
        for n in names:
            meta = json.load(open(os.path.join(a.dir, n + '.json')))
            for key, res in list(results[n].items()):
                if '-' not in key:
                    continue
                c, _ = classify(meta, res, key)
                if c in ('agree', 'skip'):
                    continue
                again = one_st(a.dir, n, key)
                again['batch'] = res.get('msg', 'values differ')
                results[n][key] = again
    with open(os.path.join(a.dir, 'results.json'), 'w') as f:
        json.dump(results, f, indent=1)
    cmd_report(a)


# ============================================================== shrink

def bf_from_spec(name, spec):
    """Render a bit-field program from its description alone (used by `shrink`)."""
    p = Prog(name, 'bf')
    members = []
    rev = {v: k for k, v in TYPES.items()}
    for l in spec:
        w = l.split()
        if w[:2] == ['m', 'b']:
            members.append(('b', rev[(int(w[2]), w[3] == 's')], int(w[4])))
        elif w[:2] == ['m', 'p']:
            members.append(('p', rev[(int(w[2]), w[3] == 's')], 0))
    fields = []
    for i, (k, ty, w) in enumerate(members):
        fields.append('    %s f%d%s;' % (ty, i, ' : %d' % w if k == 'b' else ''))
    p.spec += [l for l in spec if l.startswith('m ')]
    p.decls.append('struct S\n{\n%s\n};' % '\n'.join(fields))
    p.decls.append('[noinline] S passThrough(S x) { return x; }')
    for ty in sorted({ty for _, ty, _ in members}):
        p.decls.append('void addTo(inout %s x, int d) { x = %s(x + d); }' % (ty, ty))
    saved = False
    for l in spec:
        w = l.split()
        if not w or w[0] in ('prog', 'kind', 'm'):
            continue
        p.spec.append(l)
        if w[:2] == ['init', 'zero']:
            p.body.append('S s = {};')
        elif w[:2] == ['init', 'list']:
            p.body.append('S s = { %s };' % ', '.join(p.inp(int(v)) for v in w[2:]))
        elif w[:2] == ['op', 'set']:
            p.body.append('s.f%s = %s;' % (w[2], p.val_of(int(w[3]), members[int(w[2])][1])))
        elif w[:2] == ['op', 'add']:
            p.body.append('s.f%s += %s;' % (w[2], p.val_of(int(w[3]), members[int(w[2])][1])))
        elif w[:2] == ['op', 'inc']:
            p.body.append('s.f%s++;' % w[2])
        elif w[:2] == ['op', 'dec']:
            p.body.append('s.f%s--;' % w[2])
        elif w[:2] == ['op', 'inout']:
            p.body.append('addTo(s.f%s, %s);' % (w[2], p.inp(int(w[3]))))
        elif w[:2] == ['op', 'copy']:
            p.body.append('s = passThrough(s);')
        elif w[:2] == ['op', 'save']:
            p.body.append('{ S saved = s;')
            saved = True
        elif w[:2] == ['op', 'restore']:
            if saved:
                p.body.append('s = saved; }')
                saved = False
            else:
                p.spec.pop()
        elif w[0] == 'read':
            p.body += p.out('s.f%s' % w[1], members[int(w[1])][1])
        elif w[0] == 'size':
            p.body += p.out('sizeof(S)', 'int')
        elif w[0] == 'raw':
            gs = bf_groups(members)
            if len(gs) != 1 or any(k == 'p' for k, _, _ in members):
                p.spec.pop()
                continue
            uty = {8: 'uint8_t', 16: 'uint16_t', 32: 'uint', 64: 'uint64_t'}[gs[0]]
            p.body += p.out('bit_cast<%s>(s)' % uty, uty)
    if saved:
        p.body.append('}')
    return p


def write_prog(d, p):
    spec_path = os.path.join(d, p.name + '.spec.txt')
    with open(spec_path, 'w') as f:
        f.write('\n'.join(p.spec) + '\n')
    out = subprocess.run([ORACLE, spec_path], capture_output=True, text=True, check=True).stdout
    vals = dict((l.split()[0], l.split()[1:]) for l in out.splitlines())
    meta = {'name': p.name, 'kind': p.kind, 'spec': p.spec, 'inputs': p.inputs, 'nout': p.nout,
            'widths': p.widths, 'expected': expected_words(vals[p.name], p.widths)}
    for form in ('main', 'exe', 'comp', 'compc'):
        src = render(p, form)
        if form in ('comp', 'compc'):
            src += checks(meta['expected'])
        with open(os.path.join(d, '%s.%s.slang' % (p.name, form)), 'w') as f:
            f.write(src)
    with open(os.path.join(d, p.name + '.json'), 'w') as f:
        json.dump(meta, f)
    return meta


def disagrees(d, name, runner):
    meta = json.load(open(os.path.join(d, name + '.json')))
    res = one_st(d, name, runner) if '-' in runner else LOCAL[runner](d, name)
    c, _ = classify(meta, res, runner)
    return c == 'differ'


def cmd_shrink(a):
    """Greedy shrinking of a bit-field program: drop members (with the lines that use them), then
    single lines, while RUNNER still disagrees with the oracle. Writes DIR/shrink/NAME_min.*."""
    meta = json.load(open(os.path.join(a.dir, a.name + '.json')))
    if meta['kind'] != 'bf':
        print('shrink is implemented for the bit-field family only; cut other programs by hand')
        return
    d = os.path.join(a.dir, 'shrink')
    os.makedirs(d, exist_ok=True)
    spec = [l for l in meta['spec'] if not l.startswith(('prog', 'kind'))]
    name = a.name + '_min'

    def ok(sp):
        p = bf_from_spec(name, ['prog ' + name, 'kind bf'] + sp)
        if not any(l.startswith(('read', 'raw', 'size')) for l in sp):
            return False
        write_prog(d, p)
        return disagrees(d, name, a.runner)

    if not ok(spec):
        print('the program does not disagree on', a.runner)
        return
    changed = True
    while changed:
        changed = False
        # drop a member: remove it and every line that names it, re-index the rest
        nm = sum(1 for l in spec if l.startswith('m '))
        for i in range(nm):
            cand, mi = [], -1
            for l in spec:
                w = l.split()
                if w[0] == 'm':
                    mi += 1
                    if mi == i:
                        continue
                    cand.append(l)
                    continue
                idx = None
                if w[0] == 'read':
                    idx = 1
                elif w[0] == 'op' and len(w) > 2 and w[1] in ('set', 'add', 'inc', 'dec', 'inout'):
                    idx = 2
                if idx is not None:
                    j = int(w[idx])
                    if j == i:
                        continue
                    if j > i:
                        w[idx] = str(j - 1)
                    l = ' '.join(w)
                cand.append(l)
            if ok(cand):
                spec, changed = cand, True
                break
        if changed:
            continue
        for k in range(len(spec)):
            if spec[k].startswith(('m ', 'init')):
                continue
            cand = spec[:k] + spec[k + 1:]
            if ok(cand):
                spec, changed = cand, True
                break
    p = bf_from_spec(name, ['prog ' + name, 'kind bf'] + spec)
    m = write_prog(d, p)
    print('minimal description:')
    print('\n'.join(spec))
    print('expected words:', m['expected'])
    print('files:', os.path.join(d, name + '.*.slang'))


# ============================================================== report

def cmd_report(a):
    res = json.load(open(os.path.join(a.dir, 'results.json')))
    names = sorted(res)
    tot = collections.defaultdict(collections.Counter)
    per_seed = collections.defaultdict(collections.Counter)
    details = collections.defaultdict(list)
    for n in names:
        meta = json.load(open(os.path.join(a.dir, n + '.json')))
        seed = n.split('_')[1]
        for r, rr in res[n].items():
            c, msg = classify(meta, rr, r)
            tot[r][c] += 1
            per_seed[seed][c] += 1
            if c not in ('agree', 'skip'):
                details[(r, c)].append((n, msg))
    print('== totals per runner (programs)')
    for r in sorted(tot):
        print('  %-10s %s' % (r, dict(tot[r])))
    print('== totals per seed (runner results)')
    for s in sorted(per_seed):
        print('  %-6s %s' % (s, dict(per_seed[s])))
    print('== disagreements and errors')
    for (r, c), items in sorted(details.items()):
        msgs = collections.Counter(re.sub(r'\d+', '#', m)[:150] for _, m in items)
        print('  [%s] %s: %d' % (r, c, len(items)))
        for m, k in msgs.most_common(6):
            ex = next(n for n, mm in items if re.sub(r'\d+', '#', mm)[:150] == m)
            print('     %3d x %s   e.g. %s' % (k, m, ex))
    if getattr(a, 'json', None):
        with open(a.json, 'w') as f:
            json.dump({r: dict(c) for r, c in tot.items()}, f, indent=1)


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd', required=True)
    g = sp.add_parser('gen')
    g.add_argument('dir')
    g.add_argument('--seed', type=int, default=1)
    g.add_argument('--count', type=int, default=30)
    g.add_argument('--families', default='bf,enum,init')
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=4)
    r.add_argument('--runners', default='slangi,exe,st,metal,hlsl,glsl,spirv,wgsl')
    s = sp.add_parser('shrink')
    s.add_argument('dir')
    s.add_argument('name')
    s.add_argument('runner')
    rp = sp.add_parser('report')
    rp.add_argument('dir')
    rp.add_argument('--json')
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'shrink': cmd_shrink, 'report': cmd_report}[a.cmd](a)


if __name__ == '__main__':
    main()

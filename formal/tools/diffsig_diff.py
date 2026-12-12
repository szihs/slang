#!/usr/bin/env python3
"""Differential harness for the signatures of `fwd_diff(f)` / `bwd_diff(f)` and for the checking
rules of `[Differentiable]` bodies, against the Lean model `Slang.DiffSig` (oracle
`formal/DiffSigOracle.lean`, executable `diffsig-oracle`).

Two families of generated programs:

  S-cases  `[Differentiable] R f(DIR [no_diff] T p0, float x)` for every parameter type T, direction,
           `no_diff` flag, result type R and mode (fwd, bwd, ff = fwd_diff(fwd_diff f),
           bf = bwd_diff(fwd_diff f)). The oracle gives the argument kinds of the derivative call,
           whether the program must compile, and the exact values it must print. Each case also
           has off-by-one twins (a plain value where a pair is expected, a missing or extra
           result derivative, an rvalue where an `inout` pair is expected, a pair where a plain
           value is expected, a store into a `no_diff` parameter without `detach`), which the
           model says must be rejected.
  B-cases  random bodies over the rules model `Slang.DiffSig.Rules` (non-differentiable calls,
           `no_diff`, `detach`, `[TreatAsDifferentiable]`, stores into a `no_diff` field). The
           oracle says accept or reject and gives the forward-mode value.

Every program is written in three forms:
  NAME.main.slang   `void main()` printing through `emit`         -> slangi
  NAME.exe.slang    `export __extern_cpp int main()`               -> slangc -target exe, run
  NAME.comp.slang   compute shader writing a float buffer          -> Metal (mtlrun), compile-only
                                                                      hlsl+dxc, glsl+glslang,
                                                                      spirv (validated), wgsl, metal
Twins are compiled with `-target cpp` only (front end and IR checks).

Outcome classes per runner: agree, differ (wrong value), reject (front-end error; code kept),
ice (internal error / crash / assert), timeout, accepted-but-should-reject, skip.

Usage (from the repository root):
  python3 -I formal/tools/diffsig_diff.py gen DIR [--seed S] [--count N] [--modes fwd,bwd,ff,bf]
                                                [--bodies N]
  python3 -I formal/tools/diffsig_diff.py run DIR [--jobs 3] [--runners slangi,exe,metal,hlsl,glsl,spirv,wgsl,metalc,twins]
  python3 -I formal/tools/diffsig_diff.py report DIR
"""

import argparse
import collections
import concurrent.futures
import itertools
import json
import os
import random
import re
import struct
import subprocess
import sys
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.join(REPO, 'build', 'Debug', 'bin')
LIB = os.path.join(REPO, 'build', 'Debug', 'lib')
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'diffsig-oracle')
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'diffsig')
MTLRUN = os.path.join(SCRATCH, 'bin', 'mtlrun')
ENV = dict(os.environ, DYLD_LIBRARY_PATH=LIB, LD_LIBRARY_PATH=LIB)
COMPILE_T = 60
NOUT = 64

TYPES = ['f32', 'f64', 'f16', 'v2', 'm22', 'a2', 'S', 'F', 'C', 'int', 'tup']
DIRS = ['in', 'out', 'inout']
RETS = [('f32', 0), ('v2', 0), ('F', 0), ('int', 0), ('void', 0), ('f32', 1)]
MODES = ['fwd', 'bwd', 'ff', 'bf']

# ------------------------------------------------------------------ Slang spellings of the types

SLANG = {'f32': 'float', 'f64': 'double', 'f16': 'half', 'v2': 'float2', 'm22': 'float2x2',
         'a2': 'float[2]', 'S': 'S', 'F': 'F', 'C': 'C', 'int': 'int', 'tup': 'Tuple<float, float>',
         'void': 'void'}
DIFF = {'S': 'S.Differential', 'C': 'CD'}          # T.Differential when it is not T


def decl(ty, name, init=None):
    """`T name [= init];` with the array suffix where Slang wants it."""
    if ty == 'a2':
        s = 'float %s[2]' % name
    else:
        s = '%s %s' % (SLANG[ty], name)
    return s + (' = %s;' % init if init is not None else ';')


def ddecl(ty, name, init):
    if ty == 'a2':
        return 'float %s[2] = %s;' % (name, init)
    return '%s %s = %s;' % (DIFF.get(ty, SLANG[ty]), name, init)


def init(ty, v):
    """A value of type ty whose every component is v (v a Slang float literal)."""
    return {'f32': v, 'f64': 'double(%s)' % v, 'f16': 'half(%s)' % v, 'v2': 'float2(%s, %s)' % (v, v),
            'm22': 'float2x2(%s, %s, %s, %s)' % (v, v, v, v), 'a2': '{%s, %s}' % (v, v),
            'S': '{%s, %s, 1}' % (v, v), 'F': '{%s, %s}' % (v, v), 'C': '{%s}' % v, 'int': '1',
            'tup': 'makeTuple(%s, %s)' % (v, v)}[ty]


def dinit(ty, v):
    """A value of T.Differential whose every component is v."""
    return {'S': '{%s}' % v, 'C': '{%s}' % v}.get(ty, init(ty, v) if ty != 'int' else None)


def sigma(ty):
    return {'f32': 'p0', 'f64': 'float(p0)', 'f16': 'float(p0)', 'v2': 'p0.x + p0.y',
            'm22': 'p0[0][0] + p0[0][1] + p0[1][0] + p0[1][1]', 'a2': 'p0[0] + p0[1]',
            'S': 'p0.a + p0.b + float(p0.c)', 'F': 'p0.x + p0.y', 'C': 'p0.v', 'int': 'float(p0)',
            'tup': 'p0._0 + p0._1'}[ty]


def mk(ty, t):
    return {'f32': 'p0 = %s;', 'f64': 'p0 = double(%s);', 'f16': 'p0 = half(%s);',
            'v2': 'p0 = float2(%s, %s);', 'm22': 'p0 = float2x2(%s, %s, %s, %s);',
            'a2': 'p0[0] = %s; p0[1] = %s;', 'S': 'p0.a = %s; p0.b = 0.0; p0.c = 0;',
            'F': 'p0.x = %s; p0.y = %s;', 'C': 'p0.v = %s;', 'int': 'p0 = int(%s);',
            'tup': 'p0 = makeTuple(%s, %s);'}[ty].replace('%s', t)


def mkret(ret):
    return {'f32': 'return t;', 'v2': 'return float2(t, t);', 'F': 'F r; r.x = t; r.y = t; return r;',
            'int': 'return int(t);', 'void': ''}[ret]


PRELUDE = '''struct S : IDifferentiable { float a; no_diff float b; int c; };
struct F : IDifferentiable { float x; float y; };
struct CD : IDifferentiable { float y; };
struct C : IDifferentiable
{
    typealias Differential = CD;
    [DerivativeMember(CD.y)] float v;
    [Differentiable] static CD dzero() { CD r = { 0.0 }; return r; }
    [Differentiable] static CD dadd(CD a, CD b) { CD r = { a.y + b.y }; return r; }
};
'''

EMIT_CPU = '[noinline] void emit(float v) { printf("%f\\n", v); }\n'


def render_f(c, detach_nd=True):
    ty, dr, nd, ret, retnd = c['ty'], c['dir'], c['nd'], c['ret'], c['retnd']
    pdecl = ('no_diff ' if nd else '') + SLANG[ty] + ' p0'
    if ty == 'a2':
        pdecl = ('no_diff ' if nd else '') + 'float p0[2]'
    dirkw = {'in': '', 'out': 'out ', 'inout': 'inout '}[dr]
    rty = ('no_diff ' if retnd else '') + SLANG[ret]
    body = []
    if dr in ('in', 'inout'):
        body.append('float s = %s + 2.0 * x;' % sigma(ty))
    else:
        body.append('float s = 2.0 * x;')
    body.append('float t = s * s;')
    if dr in ('out', 'inout'):
        body.append(mk(ty, 'detach(t)' if (nd and detach_nd) else 't'))
    if ret != 'void':
        body.append(mkret(ret))
    return '[Differentiable]\n%s f(%s%s, float x)\n{\n    %s\n}\n' % (rty, dirkw, pdecl, '\n    '.join(body))


def pairty(ty, level):
    s = 'float[2]' if ty == 'a2' else SLANG[ty]
    for _ in range(level):
        s = 'DifferentialPair<%s>' % s
    return s


def render_call(c, args, twin=None):
    """Statements of main that set up the arguments, call the derivative and leave results in
    p0 / px / r. Returns (lines, expression-of-call-args-list)."""
    ty, mode, ret = c['ty'], c['mode'], c['ret']
    L = []
    a0, ax = args['p0'], args['x']
    call = []
    # ---- p0
    k, d = a0['kind'], a0['dir']
    if k == 'absent':
        pass
    elif k == 'plain':
        if d == 'out':
            L.append(decl(ty, 'p0'))
        else:
            L.append(decl(ty, 'p0', init(ty, '1.0')))
        call.append('p0')
    elif k == 'diff':                       # bwd of a differentiable out parameter
        L.append(ddecl(ty, 'p0', dinit(ty, '1.0')))
        call.append('p0')
    elif k == 'pair':
        if mode == 'fwd' and d == 'out':
            L.append('%s p0;' % pairty(ty, 1))
        else:
            L.append(decl(ty, 'p0v', init(ty, '1.0')))
            L.append(ddecl(ty, 'd0v', dinit(ty, '1.0')))
            L.append('var p0 = diffPair(p0v, d0v);')
        call.append('p0')
    elif k == 'pair2':
        if mode == 'ff' and d == 'out':
            L.append('%s p0;' % pairty(ty, 2))
        else:
            L.append(decl(ty, 'p0v', init(ty, '1.0')))
            L.append(ddecl(ty, 'd0v', dinit(ty, '1.0')))
            L.append(ddecl(ty, 'z0v', dinit(ty, '0.0')))
            if mode == 'ff':
                L.append('var p0 = diffPair(diffPair(p0v, d0v), diffPair(d0v, z0v));')
            else:
                L.append('var p0 = diffPair(diffPair(p0v, d0v), diffPair(d0v, d0v));')
        call.append('p0')
    # ---- x
    if mode == 'fwd':
        L.append('var px = diffPair(2.0, 1.0);')
    elif mode == 'bwd':
        L.append('var px = diffPair(2.0, 5.0);')          # initial derivative ignored (guide:947)
    elif mode == 'ff':
        L.append('var px = diffPair(diffPair(2.0, 1.0), diffPair(1.0, 0.0));')
    else:
        L.append('var px = diffPair(diffPair(2.0, 1.0), diffPair(7.0, 7.0));')
    call.append('px')
    # ---- result derivative
    if 'dres' in args:
        if mode == 'bwd':
            L.append(ddecl(ret, 'dres', dinit(ret, '1.0')))
        else:
            L.append(ddecl(ret, 'dres1', dinit(ret, '1.0')))
            L.append('var dres = diffPair(dres1, dres1);')
        call.append('dres')
    # ---- twins
    if twin == 'plainpair':
        call[call.index('px')] = '2.0'
    elif twin == 'rvalue':
        call[call.index('px')] = 'diffPair(2.0)' if mode == 'bwd' else 'diffPair(diffPair(2.0, 1.0))'
    elif twin == 'nodres':
        call = call[:-1]
    elif twin == 'extradres':
        call.append('1.0')
    elif twin == 'pairnd':
        if 'p0' in call:
            if ty == 'int':
                L.append('var p0q = diffPair(1.0);')
            else:
                L.append(decl(ty, 'p0vq', init(ty, '1.0')))
                L.append('var p0q = diffPair(p0vq);')
            call[call.index('p0')] = 'p0q'
    op = {'fwd': 'fwd_diff(f)', 'bwd': 'bwd_diff(f)', 'ff': 'fwd_diff(fwd_diff(f))',
          'bf': 'bwd_diff(fwd_diff(f))'}[mode]
    has_r = mode in ('fwd', 'ff') and ret != 'void'
    L.append('%s%s(%s);' % ('let r = ' if has_r else '', op, ', '.join(call)))
    return L


def render_s(c, form, twin=None):
    f = render_f(c, detach_nd=(twin != 'ndassign'))
    L = render_call(c, c['args'], twin)
    exps = c['exp']
    if form == 'comp':
        outs = ['outp[%d] = float(%s);' % (i, e) for i, (e, _) in enumerate(exps)]
        return (PRELUDE + f + '\nRWStructuredBuffer<float> outp;\n[numthreads(1, 1, 1)]\nvoid computeMain()\n{\n    '
                + '\n    '.join(L + outs) + '\n}\n')
    outs = ['emit(float(%s));' % e for e, _ in exps]
    head = 'void main()\n{\n    ' if form == 'main' else 'export __extern_cpp int main()\n{\n    '
    tail = '\n}\n' if form == 'main' else '\n    return 0;\n}\n'
    return PRELUDE + EMIT_CPU + f + '\n' + head + '\n    '.join(L + outs) + tail


# ------------------------------------------------------------------ B-cases (body rules)

BODY_PRELUDE = '''struct H : IDifferentiable { no_diff float m; float o; };
[Differentiable] float fd(float y) { return y * y; }
float gn(float y) { return 2.0 * y; }
float gi(int k) { return 2.0 * float(k); }
[TreatAsDifferentiable] float ta(float y) { return 3.0 * y; }
'''


def rand_ex(rng, depth):
    if depth == 0 or rng.random() < 0.25:
        return rng.choice([['x0'], ['x0'], ['x1'], ['lit%d' % rng.randint(1, 3)]])
    op = rng.choice(['add', 'mul', 'callD', 'callN', 'callN', 'callNI', 'noDiff', 'detach', 'treat'])
    if op in ('add', 'mul'):
        return [op] + rand_ex(rng, depth - 1) + rand_ex(rng, depth - 1)
    return [op] + rand_ex(rng, depth - 1)


def ex_slang(toks):
    def go(i):
        t = toks[i]
        if t == 'x0':
            return 'x0', i + 1
        if t == 'x1':
            return 'x1', i + 1
        if t.startswith('lit'):
            return '%s.0' % t[3:], i + 1
        if t in ('add', 'mul'):
            a, j = go(i + 1)
            b, k = go(j)
            return '(%s %s %s)' % (a, '+' if t == 'add' else '*', b), k
        a, j = go(i + 1)
        return {'callD': 'fd(%s)', 'callN': 'gn(%s)', 'callNI': 'gi(int(%s))', 'noDiff': '(no_diff gn(%s))',
                'detach': 'detach(%s)', 'treat': 'ta(%s)'}[t] % a, j
    return go(0)[0]


def render_b(b, form):
    f = ('[Differentiable]\nfloat f(float x0, no_diff float x1)\n{\n    H h; h.m = 0.0; h.o = 0.0;\n'
         '    float l = %s;\n    h.m = %s;\n    return %s + h.m;\n}\n') % (
        ex_slang(b['dead']), ex_slang(b['store']), ex_slang(b['ret']))
    call = ['let r = fwd_diff(f)(diffPair(2.0, 1.0), 3.0);']
    if form == 'comp':
        return (BODY_PRELUDE + f + '\nRWStructuredBuffer<float> outp;\n[numthreads(1, 1, 1)]\nvoid computeMain()\n{\n    '
                + '\n    '.join(call + ['outp[0] = r.p;', 'outp[1] = r.d;']) + '\n}\n')
    head = 'void main()\n{\n    ' if form == 'main' else 'export __extern_cpp int main()\n{\n    '
    tail = '\n}\n' if form == 'main' else '\n    return 0;\n}\n'
    return BODY_PRELUDE + EMIT_CPU + f + '\n' + head + '\n    '.join(call + ['emit(r.p);', 'emit(r.d);']) + tail


def ex_value_small(toks):
    """Reject expressions whose values could leave the exact float range."""
    return len(toks) <= 14


# ------------------------------------------------------------------ gen

def run_oracle(lines):
    p = subprocess.run([ORACLE], input='\n'.join(lines) + '\n', capture_output=True, text=True, timeout=120)
    if p.returncode != 0:
        sys.exit('oracle failed: ' + p.stderr)
    return p.stdout


def parse_oracle(out):
    cases, cur = {}, None
    bodies = {}
    for line in out.splitlines():
        w = line.split(' ')
        if w[0] == 'CASE':
            cur = {'name': w[1], 'verdict': w[2], 'why': w[3], 'args': {}, 'exp': [], 'twins': []}
        elif w[0] == 'ARG':
            cur['args'][w[1]] = {'dir': w[2], 'kind': w[3]}
        elif w[0] == 'EXP':
            cur['exp'].append((w[1], int(w[2])))
        elif w[0] == 'TWIN':
            cur['twins'].append((w[1], w[2]))
        elif w[0] == 'END':
            cases[cur['name']] = cur
        elif w[0] == 'BODY':
            bodies[w[1]] = {'verdict': w[2], 'p': int(w[3]), 'd': int(w[4]), 'verdictC': w[5]}
        elif w[0] == 'BAD':
            sys.exit('oracle could not read: ' + line)
    return cases, bodies


def cmd_gen(a):
    os.makedirs(a.dir, exist_ok=True)
    rng = random.Random(a.seed)
    modes = a.modes.split(',')
    allc = []
    for mode in modes:
        for ty, dr, nd, (ret, retnd) in itertools.product(TYPES, DIRS, [0, 1], RETS):
            if mode == 'ff' and ty == 'C':
                continue          # the paths of C.Differential differ from C's; covered by fwd/bwd
            if mode == 'bf' and dr != 'in':
                continue
            allc.append({'mode': mode, 'ty': ty, 'dir': dr, 'nd': nd, 'ret': ret, 'retnd': retnd})
    if a.count and a.count < len(allc):
        allc = rng.sample(allc, a.count)
    lines = []
    for i, c in enumerate(allc):
        c['name'] = 's%04d_%s_%s_%s%s_%s%s' % (i, c['mode'], c['ty'], c['dir'], '_nd' if c['nd'] else '',
                                              c['ret'], '_nd' if c['retnd'] else '')
        lines.append('S %s %s %s %s %d %s %d' % (c['name'], c['mode'], c['ty'], c['dir'], c['nd'], c['ret'], c['retnd']))
    bodies = []
    for i in range(a.bodies):
        while True:
            b = {'dead': rand_ex(rng, 2), 'store': rand_ex(rng, 2), 'ret': rand_ex(rng, 3)}
            if all(ex_value_small(b[k]) for k in b):
                break
        b['name'] = 'b%04d' % i
        bodies.append(b)
        lines.append('B %s %s %s %s' % (b['name'], '_'.join(b['dead']), '_'.join(b['store']), '_'.join(b['ret'])))
    oc, ob = parse_oracle(run_oracle(lines))
    meta = {}
    for c in allc:
        o = oc[c['name']]
        c.update(o)
        for form in ('main', 'exe', 'comp'):
            with open(os.path.join(a.dir, '%s.%s.slang' % (c['name'], form)), 'w') as fh:
                fh.write(render_s(c, form))
        for tw, _ in c['twins']:
            with open(os.path.join(a.dir, '%s.tw-%s.slang' % (c['name'], tw)), 'w') as fh:
                fh.write(render_s(c, 'exe', twin=tw))
        meta[c['name']] = c
    for b in bodies:
        b.update(ob[b['name']])
        for form in ('main', 'exe', 'comp'):
            with open(os.path.join(a.dir, '%s.%s.slang' % (b['name'], form)), 'w') as fh:
                fh.write(render_b(b, form))
        b['exp'] = [('r.p', b['p']), ('r.d', b['d'])]
        b['twins'] = []
        meta[b['name']] = b
    with open(os.path.join(a.dir, 'meta.json'), 'w') as fh:
        json.dump(meta, fh, indent=1)
    print('wrote %d S-cases, %d B-cases (%d twins) to %s' % (len(allc), len(bodies),
          sum(len(c['twins']) for c in allc), a.dir))


# ------------------------------------------------------------------ run

def sh(cmd, timeout=COMPILE_T, env=ENV, cwd=None):
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout, env=env, cwd=cwd)
        return p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace')
    except subprocess.TimeoutExpired:
        return 'timeout', '', ''


ICE_PAT = re.compile(r'E99997|internal error|assert|Segmentation|abort compilation: .*internal|exception of', re.I)


def classify_fail(rc, text):
    m = re.search(r'error\[(E\d+)\][^\n]*', text)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if (isinstance(rc, int) and (rc < 0 or rc >= 128)) or ICE_PAT.search(text):
        mm = re.search(r'(assert failure: [^\n]*|E99997[^\n]*)', text)
        return {'status': 'ice', 'msg': (mm.group(1) if mm else 'rc=%s %s' % (rc, text.strip()[-160:]))[:200]}
    if m:
        codes = sorted(set(re.findall(r'error\[(E\d+)\]', text)))
        return {'status': 'reject', 'code': ','.join(codes), 'msg': m.group(0)[:200]}
    return {'status': 'reject', 'code': '?', 'msg': text.strip()[-200:]}


def floats(text):
    out = []
    for x in re.findall(r'^\s*(-?[0-9.]+(?:e[-+]?\d+)?|-?nan|-?inf)\s*$', text, re.M | re.I):
        try:
            out.append(float(x))
        except ValueError:
            out.append(float('nan'))
    return out


def r_slangi(d, n, meta):
    rc, out, err = sh([BIN + '/slangi', os.path.join(d, n + '.main.slang')])
    if rc != 0:
        return classify_fail(rc, err + out)
    return {'status': 'ok', 'out': floats(out)}


def r_exe(d, n, meta):
    x = os.path.join(d, n + '.bin')
    rc, out, err = sh([BIN + '/slangc', os.path.join(d, n + '.exe.slang'), '-target', 'exe', '-o', x,
                       '-Xgenericcpp', '-I' + os.path.join(REPO, 'include')])
    if rc != 0:
        if os.path.exists(x):
            os.remove(x)
        r = classify_fail(rc, err)
        if r['status'] == 'reject' and r['code'] == '?' and 'clang' in err:
            r = {'status': 'ice', 'msg': 'downstream C++: ' + re.sub(r'\s+', ' ', err)[-160:]}
        return r
    rc, out, err = sh([x], timeout=30)
    if os.path.exists(x):
        os.remove(x)
    if rc != 0:
        return {'status': 'ice', 'msg': 'run rc=%s %s' % (rc, (err + out)[-160:])}
    return {'status': 'ok', 'out': floats(out)}


def r_metal(d, n, meta):
    m = os.path.join(d, n + '.metal')
    rc, out, err = sh([BIN + '/slangc', os.path.join(d, n + '.comp.slang'), '-target', 'metal', '-entry',
                       'computeMain', '-stage', 'compute', '-o', m])
    if rc != 0:
        return classify_fail(rc, err)
    spec = os.path.join(d, n + '.mspec')
    with open(spec, 'w') as fh:
        fh.write('buf 0 %d %s\n' % (NOUT, ' '.join(['0'] * NOUT)))
    rc, out, err = sh([MTLRUN, m, 'computeMain', 'safe', spec], timeout=120)
    for x in (spec, m):
        if os.path.exists(x):
            os.remove(x)
    if rc != 0:
        return {'status': 'ice', 'msg': 'mtlrun rc=%s %s' % (rc, (err + out).strip()[:160])}
    m0 = re.search(r'^buffer\(0\):(.*)$', out, re.M)
    words = [int(w) & 0xffffffff for w in m0.group(1).split()] if m0 else []
    vals = [struct.unpack('<f', struct.pack('<I', w))[0] for w in words]
    return {'status': 'ok', 'out': vals[:len(meta['exp'])]}


def r_compile(d, n, target):
    f = os.path.join(d, n + '.comp.slang')
    ext = {'hlsl': 'hlsl', 'glsl': 'comp', 'spirv': 'spv', 'wgsl': 'wgsl', 'metal': 'metal'}[target]
    o = os.path.join(d, '%s.%s' % (n, ext))
    extra = ['-profile', 'cs_6_2'] if target == 'hlsl' else []
    env = dict(ENV)
    if target == 'spirv':
        env['SLANG_RUN_SPIRV_VALIDATION'] = '1'
    rc, out, err = sh([BIN + '/slangc', f, '-target', target, '-entry', 'computeMain', '-stage', 'compute',
                       '-o', o] + extra, env=env)
    if rc != 0:
        res = classify_fail(rc, err)
    else:
        res = {'status': 'ok'}
        if target == 'hlsl':
            rc, out, err = sh(['dxc', '-T', 'cs_6_2', '-E', 'computeMain', o, '-Fo', o + '.dxil'])
            if rc != 0:
                res = {'status': 'downstream', 'msg': 'dxc: ' + (re.search(r'error[^\n]*', err + out) or re.search(r'.*', err)).group(0)[:200]}
        elif target == 'glsl':
            rc, out, err = sh(['glslangValidator', '-V', '--target-env', 'vulkan1.2', '-S', 'comp', o, '-o', o + '.spv'])
            if rc != 0:
                mm = re.search(r'ERROR: [^\n]*', out + err)
                res = {'status': 'downstream', 'msg': 'glslang: ' + (mm.group(0) if mm else (out + err)[-160:])}
    for x in (o, o + '.dxil', o + '.spv'):
        if os.path.exists(x):
            os.remove(x)
    return res


def r_twin(d, fname):
    o = os.path.join(d, fname + '.cpp')
    rc, out, err = sh([BIN + '/slangc', os.path.join(d, fname + '.slang'), '-target', 'cpp', '-o', o])
    if os.path.exists(o):
        os.remove(o)
    if rc == 0:
        return {'status': 'ok'}
    return classify_fail(rc, err)


RUNNERS = {'slangi': r_slangi, 'exe': r_exe, 'metal': r_metal}
for _t in ('hlsl', 'glsl', 'spirv', 'wgsl'):
    RUNNERS[_t] = (lambda t: (lambda d, n, m: r_compile(d, n, t)))(_t)
RUNNERS['metalc'] = lambda d, n, m: r_compile(d, n, 'metal')


def cmd_run(a):
    meta = json.load(open(os.path.join(a.dir, 'meta.json')))
    rpath = os.path.join(a.dir, 'results.json')
    results = collections.defaultdict(dict)
    if os.path.exists(rpath):
        for k, v in json.load(open(rpath)).items():
            results[k].update(v)
    runners = a.runners.split(',')
    names = sorted(meta)
    if a.sample:
        rng = random.Random(a.sample_seed)
        s_names = [n for n in names if n.startswith('s')]
        b_names = [n for n in names if n.startswith('b')]
        k = min(a.sample, len(s_names))
        names = sorted(rng.sample(s_names, k) + rng.sample(b_names, min(len(b_names), max(1, k // 3))))
    jobs = []
    for n in names:
        m = meta[n]
        for r in runners:
            if r == 'twins':
                for tw, _ in m.get('twins', []):
                    key = 'tw-' + tw
                    if key not in results[n]:
                        jobs.append((n, key))
            elif r not in results[n]:
                if r == 'metal' and m.get('verdict') == 'reject':
                    continue
                jobs.append((n, r))
    t0 = time.time()
    with concurrent.futures.ThreadPoolExecutor(min(a.jobs, 3)) as ex:
        futs = {}
        for n, r in jobs:
            if r.startswith('tw-'):
                fn = (lambda n=n, r=r: r_twin(a.dir, '%s.%s' % (n, r)))
            else:
                fn = (lambda n=n, r=r: RUNNERS[r](a.dir, n, meta[n]))
            futs[ex.submit(fn)] = (n, r)
        done = 0
        for fut in concurrent.futures.as_completed(futs):
            n, r = futs[fut]
            try:
                results[n][r] = fut.result()
            except Exception as e:
                results[n][r] = {'status': 'harness', 'msg': repr(e)}
            done += 1
            if done % 100 == 0:
                json.dump(results, open(rpath, 'w'), indent=1)
                print('  %d/%d (%.0f s)' % (done, len(jobs), time.time() - t0), flush=True)
    json.dump(results, open(rpath, 'w'), indent=1)
    cmd_report(a)


# ------------------------------------------------------------------ report

def outcome(m, r, res):
    """Class of one runner result against the model."""
    if r.startswith('tw-'):
        want = dict(m['twins'])[r[3:]]
        if res['status'] == 'ok':
            return 'accepted-should-reject' if want == 'reject' else 'agree'
        if res['status'] == 'reject':
            return 'agree' if want == 'reject' else 'reject'
        return res['status']
    want = m['verdict']
    st = res['status']
    if st == 'ok':
        if want == 'reject':
            return 'accepted-should-reject'
        if 'out' not in res:
            return 'agree'
        exp = [v for _, v in m['exp']]
        got = res['out']
        if len(got) == len(exp) and all(abs(g - e) == 0 for g, e in zip(got, exp)):
            return 'agree'
        return 'differ'
    if st == 'reject':
        if want == 'reject':
            return 'agree'
        # B-cases: the documents' reading accepts; does the compiler's reading (Rules.errC) reject?
        return 'reject (compiler reading)' if m.get('verdictC') == 'reject' else 'reject'
    return st


def cmd_report(a):
    meta = json.load(open(os.path.join(a.dir, 'meta.json')))
    results = json.load(open(os.path.join(a.dir, 'results.json')))
    tot = collections.defaultdict(collections.Counter)
    groups = collections.defaultdict(list)
    for n, rs in results.items():
        m = meta[n]
        for r, res in rs.items():
            cls = outcome(m, r, res)
            rr = 'twins' if r.startswith('tw-') else r
            tot[rr][cls] += 1
            if cls != 'agree':
                key = (rr, cls, res.get('code') or (res.get('msg') or '')[:90])
                groups[key].append((n, r, res))
    print('== totals per runner (agree / other classes)')
    for r in sorted(tot):
        print('  %-7s %s' % (r, ', '.join('%s %d' % kv for kv in sorted(tot[r].items()))))
    print('== groups of non-agreeing results')
    for key in sorted(groups, key=lambda k: (-len(groups[k]), k)):
        items = groups[key]
        print('  [%s] %-22s %4d  %s' % (key[0], key[1], len(items), key[2]))
        for n, r, res in items[:4]:
            extra = ''
            if 'out' in res:
                extra = ' got %s exp %s' % ([round(x, 3) for x in res['out'][:8]], [v for _, v in meta[n]['exp']][:8])
            print('      %s %s%s' % (n, r, extra))
    with open(os.path.join(a.dir, 'report.json'), 'w') as fh:
        json.dump({r: dict(c) for r, c in tot.items()}, fh, indent=1)


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd', required=True)
    g = sp.add_parser('gen')
    g.add_argument('dir')
    g.add_argument('--seed', type=int, default=1)
    g.add_argument('--count', type=int, default=0)
    g.add_argument('--modes', default='fwd,bwd,ff,bf')
    g.add_argument('--bodies', type=int, default=0)
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=3)
    r.add_argument('--sample', type=int, default=0, help='run only on N S-cases (and N/3 B-cases)')
    r.add_argument('--sample-seed', type=int, default=7)
    r.add_argument('--runners', default='slangi,exe,twins,hlsl,glsl,spirv,wgsl,metalc,metal')
    p = sp.add_parser('report')
    p.add_argument('dir')
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'report': cmd_report}[a.cmd](a)


if __name__ == '__main__':
    main()

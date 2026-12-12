#!/usr/bin/env python3
"""Differential harness for modules, visibility, namespaces and name lookup.

Each generated program is a set of 2-5 modules (1-3 files each: a primary file with `module m;`
and `__include`d files with `implementing m;`), declarations named `x` at every visibility in
every position (top level, namespace, struct member, extension member, local variable), `import`
and `__exported import` edges, optional `using`, and ONE use of `x` from a chosen use site.

The description in the input language of `modules-oracle` (formal/Slang/Modules/Oracle.lean)
is written to NAME/prog.txt; the oracle gives the outcome under the compiler's rules (C), the
documented rules (D) and two single-rule variants (CS, CI).  Every declaration named `x`
yields 100 + its id when used, so the printed value says which one was chosen.

Runners (each compares with C; a C/D difference is a known document/compiler difference):
  front    slangc on the use-site module (front end only), diagnostic class
  slangi   slangi on an entry file that imports the use-site module; printed value
  exe      slangc -target exe on an entry file; printed value
  bin      every module compiled to NAME.slang-module in dependency order from its own staging
           directory with only the binaries of its imports on -I, then the exe entry against
           the binaries only; diagnostic class at the use-site module and printed value
  isrc     module sources found through -I from a separate directory; printed value
  spirv    compute entry, -target spirv with SLANG_RUN_SPIRV_VALIDATION=1; compile status
  cmdline  the module primary files given on the command line next to the exe entry (one
           translation unit, guide 08:203); observation only, never compared

Usage (from the repository root, `python3 -I formal/tools/modules_diff.py ...`):
  gen    DIR --seed S --count N
  run    DIR [--jobs 4] [--runners front,slangi,exe,bin,isrc,spirv,cmdline]
  shrink DIR NAME RUNNER
  report DIR [--json OUT]
"""

import argparse
import collections
import concurrent.futures
import copy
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
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'modules-oracle')
ENV = dict(os.environ, DYLD_LIBRARY_PATH=LIB, LD_LIBRARY_PATH=LIB)
VISKW = {'pub': 'public ', 'int': 'internal ', 'priv': 'private ', None: ''}
VRANK = {'priv': 0, 'int': 1, 'pub': 2}
MODNAMES = ['ma', 'mb', 'm_c', 'md', 'm_e']

# ============================================================== program description
#
# A program is a dict:
#   mods:    [{id, name, files: [fid...], legacy, v2026}]  (files[0] is the primary file)
#   files:   {fid: {mod, stem}}                              (stem: file name without .slang)
#   decls:   [{id, name, kind, vis, parent, mod, file, late}] kind: fn:N val ty ns agg ext:T
#   imports: [{mod, file, target, exported}]
#   usings:  [{file, ns}]
#   use:     {mod, file, container, call, form, cls}  cls: fn | val | ty ; form: bare|mem:ID|qual:NS
#   site:    {kind: top|method|ext|ns|init, decl: id}       (how probe() reaches the use)


def file_stem(modname, k):
    base = modname.replace('_', '-')
    return base if k == 0 else '%s-h%d' % (base, k)


def eff_vis(p, d):
    """Effective visibility per the model (only used to pick legal member modifiers)."""
    m = p['mods'][d['mod']]
    if d['vis']:
        return d['vis']
    par = by_id(p, d['parent']) if d['parent'] is not None else None
    if par is not None:
        if m['v2026'] and par['kind'] == 'agg':
            return eff_vis(p, par)
    if m['legacy']:
        return 'pub'
    if d['kind'] == 'ns':
        return 'pub'
    return 'int'


def by_id(p, i):
    for d in p['decls']:
        if d['id'] == i:
            return d
    return None


def gen_prog(rng, name):
    p = {'name': name, 'mods': [], 'files': {}, 'decls': [], 'imports': [], 'usings': []}
    nmod = rng.randint(2, 5)
    fid = 0
    for i in range(nmod):
        legacy = rng.random() < 0.15
        v2026 = (not legacy) and rng.random() < 0.3
        nf = 1 if legacy else rng.choice([1, 1, 2, 3])
        files = []
        for k in range(nf):
            p['files'][fid] = {'mod': i, 'stem': file_stem(MODNAMES[i], k)}
            files.append(fid)
            fid += 1
        p['mods'].append({'id': i, 'name': MODNAMES[i], 'files': files, 'legacy': legacy, 'v2026': v2026})
    U = nmod - 1 if rng.random() < 0.8 else rng.randrange(1, nmod)
    # imports: module i may import j < i
    for i in range(nmod):
        for j in range(i):
            pr = 0.7 if i == U else 0.45
            if rng.random() < pr:
                f = rng.choice(p['mods'][i]['files'])
                p['imports'].append({'mod': i, 'file': f, 'target': j, 'exported': rng.random() < 0.35})
    nid = [1]

    def new(name, kind, vis, parent, mod, file, late=False):
        d = {'id': nid[0], 'name': name, 'kind': kind, 'vis': vis, 'parent': parent, 'mod': mod,
             'file': file, 'late': late}
        nid[0] += 1
        p['decls'].append(d)
        return d

    def pick_vis(mod, parent=None, allow_priv=False):
        if p['mods'][mod]['legacy']:
            return None
        cands = [None, 'pub', 'int']
        if allow_priv:
            cands.append('priv')
        if parent is not None:
            cap = VRANK[eff_vis(p, parent)]
            cands = [c for c in cands if c is None or VRANK[c] <= cap]
        return rng.choice(cands)

    cls = rng.choice(['fn', 'fn', 'val', 'ty'])

    def cand_kind():
        if cls == 'fn':
            return 'fn:%d' % rng.choice([0, 0, 1, 2])
        return cls

    # struct S0 (in a module that U can reach, or U itself), extensions, namespaces
    ms = rng.randrange(0, U + 1)
    sf = rng.choice(p['mods'][ms]['files'])
    S = new('S0', 'agg', None if p['mods'][ms]['legacy'] else ('pub' if ms != U or rng.random() < 0.6 else rng.choice([None, 'int'])),
            None, ms, sf)
    exts = []
    for m in range(nmod):
        if m != ms and not any(i['mod'] == m and i['target'] == ms for i in p['imports']):
            continue
        if m < ms:
            continue
        if rng.random() < 0.45:
            f = rng.choice(p['mods'][m]['files'])
            ev = None if p['mods'][m]['legacy'] else rng.choice([None, 'pub', 'pub'])
            if m != ms and eff_vis(p, S) != 'pub':
                continue
            exts.append(new('_', 'ext:%d' % S['id'], ev, None, m, f))
    nss = []
    for m in range(nmod):
        for f in p['mods'][m]['files']:
            if rng.random() < 0.3:
                nss.append(new('N0', 'ns', None, None, m, f))
    # the use site
    site_kinds = ['top', 'top', 'method', 'ns', 'ext', 'init']
    sk = rng.choice(site_kinds)
    uf = rng.choice(p['mods'][U]['files'])
    if sk == 'ext':
        ue = [e for e in exts if e['mod'] == U]
        if not ue:
            sk = 'top'
    if sk in ('method', 'init') and (ms != U):
        sk = 'top'
    if sk == 'ns':
        un = [n for n in nss if n['mod'] == U]
        if not un:
            un = [new('N0', 'ns', None, None, U, uf)]
            nss.append(un[0])
    if sk == 'top':
        site = new('site%d' % nid[0], 'fn:0', None, None, U, uf)
        container = site
    elif sk == 'method':
        site = new('site%d' % nid[0], 'fn:0', None if p['mods'][U]['legacy'] else None, S['id'], U, S['file'])
        container = site
    elif sk == 'init':
        site = S
        container = S
    elif sk == 'ext':
        e = rng.choice([e for e in exts if e['mod'] == U])
        site = new('site%d' % nid[0], 'fn:0', None, e['id'], U, e['file'])
        container = site
    else:
        n = rng.choice([n for n in nss if n['mod'] == U])
        site = new('site%d' % nid[0], 'fn:0', None, n['id'], U, n['file'])
        container = site
    p['site'] = {'kind': sk, 'decl': site['id']}
    # candidates named x
    ncand = rng.randint(1, 5)
    used = set()

    def fresh(key, k):
        # One declaration per (scope, signature): two in one scope of one module would be a
        # redefinition, which is a separate family (Part C), not a lookup question.
        kk = (key, k if k.startswith('fn') else 'v')
        if kk in used:
            return False
        used.add(kk)
        return True

    for _ in range(ncand):
        where = rng.choice(['top', 'top', 'top', 'ns', 'S', 'ext', 'local'])
        seen = [j for j in range(nmod) if j != U and reaches(p, U, j)]
        r = rng.random()
        m = U if r < 0.35 else (rng.choice(seen) if seen and r < 0.8 else rng.randrange(nmod))
        f = rng.choice(p['mods'][m]['files'])
        k = cand_kind()
        if where == 'top' and not fresh(('top', m), k):
            continue
        if where == 'ns' and not fresh(('ns', m), k):
            continue
        if where == 'S' and not fresh(('S', ms), k):
            continue
        if where == 'local' and not fresh(('local',), k):
            continue
        if where == 'ext' and exts:
            e0 = rng.choice(exts)
            if not fresh(('S', e0['mod']), k):
                continue
        if where == 'top':
            new('x', k, pick_vis(m), None, m, f)
        elif where == 'ns':
            ns_here = [n for n in nss if n['mod'] == m]
            if not ns_here:
                n = new('N0', 'ns', None, None, m, f)
                nss.append(n)
            else:
                n = rng.choice(ns_here)
            new('x', k, pick_vis(m, n), n['id'], m, n['file'])
        elif where == 'S':
            new('x', k, pick_vis(ms, S, allow_priv=(k != 'ty')), S['id'], ms, S['file'])
        elif where == 'ext' and exts and cls != 'val':
            e = e0
            new('x', k, pick_vis(e['mod'], e, allow_priv=(k != 'ty')), e['id'], e['mod'], e['file'])
        elif where == 'local' and cls == 'val' and sk != 'init':
            new('x', 'val', None, site['id'], U, site['file'], late=rng.random() < 0.3)
    # using
    if any(reaches(p, U, n['mod']) for n in nss) and rng.random() < 0.25:
        p['usings'].append({'file': uf if sk != 'top' else site['file'], 'ns': 'N0'})
    # the use
    forms = ['bare', 'bare', 'bare']
    if any(n for n in nss):
        forms.append('qual:N0')
    if sk == 'top' or rng.random() < 0.3:
        forms.append('mem:%d' % S['id'])
    form = rng.choice(forms)
    call = None
    if cls == 'fn':
        call = rng.choice([0, 0, 1, 2])
    p['use'] = {'mod': U, 'file': site['file'] if sk != 'init' else S['file'], 'container': container['id'],
                'call': call, 'form': form, 'cls': cls}
    # A legacy use-site module cannot have `public probe()`; a struct used from another module's
    # extension or member form must be reachable: make every import of S's module explicit for U.
    if ms != U and form.startswith('mem') and not reaches(p, U, ms):
        p['imports'].append({'mod': U, 'file': p['mods'][U]['files'][0], 'target': ms, 'exported': False})
    if sk == 'ext' and ms != U and not reaches(p, U, ms):
        p['imports'].append({'mod': U, 'file': p['mods'][U]['files'][0], 'target': ms, 'exported': False})
    return p


def reaches(p, m, t, seen=None):
    """Does module m see module t through its imports (compiler rule)?"""
    def exports(a):
        out = {a}
        stack = [a]
        while stack:
            b = stack.pop()
            for i in p['imports']:
                if i['mod'] == b and i['exported'] and i['target'] not in out:
                    out.add(i['target'])
                    stack.append(i['target'])
        return out
    if m == t:
        return True
    return any(i['mod'] == m and t in exports(i['target']) for i in p['imports'])


# ============================================================== oracle input

def oracle_text(p):
    out = ['prog ' + p['name']]
    for m in p['mods']:
        out.append('mod %d %d %d %d' % (m['id'], m['files'][0], int(m['legacy']), int(m['v2026'])))
    for d in p['decls']:
        out.append('decl %d %s %s %s %s %d %d%s' % (
            d['id'], d['name'], d['kind'], {'pub': 'pub', 'int': 'int', 'priv': 'priv', None: '-'}[d['vis']],
            '-' if d['parent'] is None else d['parent'], d['mod'], d['file'], ' late' if d['late'] else ''))
    for i in p['imports']:
        out.append('import %d %d %d %d' % (i['mod'], i['file'], i['target'], int(i['exported'])))
    for u in p['usings']:
        out.append('using %d %s' % (u['file'], u['ns']))
    u = p['use']
    out.append('use %d %d %s x %s %s%s' % (u['mod'], u['file'], u['container'],
                                            '-' if u['call'] is None else u['call'], u['form'],
                                            ' tycall' if u['cls'] == 'ty' else ''))
    out.append('end')
    return '\n'.join(out) + '\n'


def run_oracle(texts):
    path = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'modules', 'oracle-in-%d.txt' % os.getpid())
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(''.join(texts))
    out = subprocess.run([ORACLE, path], capture_output=True, text=True, check=True, timeout=120).stdout
    os.remove(path)
    res = {}
    for line in out.strip().split('\n'):
        name, rest = line.split(' ', 1)
        res[name] = dict(kv.split('=') for kv in rest.split())
    return res


# ============================================================== rendering

def use_expr(p):
    u = p['use']
    form = u['form']
    prefix = ''
    if form.startswith('mem:'):
        prefix = by_id(p, int(form[4:]))['name'] + '.'
    elif form.startswith('qual:'):
        prefix = form[5:] + '.'
    if u['cls'] == 'fn':
        return '%sx(%s)' % (prefix, ', '.join(['0'] * u['call']))
    if u['cls'] == 'val':
        return prefix + 'x'
    return prefix + 'x.id()'


def render_decl(p, d, ind):
    sp = '    ' * ind
    kw = VISKW[d['vis']]
    par = by_id(p, d['parent']) if d['parent'] is not None else None
    in_type = par is not None and (par['kind'] == 'agg' or par['kind'].startswith('ext'))
    st = 'static ' if in_type else ''
    k = d['kind']
    kids = [c for c in p['decls'] if c['parent'] == d['id']]
    site = p['site']
    if k.startswith('fn:'):
        n = int(k[3:])
        params = ', '.join('int a%d' % i for i in range(n))
        if d['id'] == site['decl'] and site['kind'] != 'init':
            lines = [sp + '%s%sint %s(%s)' % (kw, st, d['name'], params), sp + '{']
            for c in kids:
                if not c['late']:
                    lines.append(sp + '    int %s = %d;' % (c['name'], 100 + c['id']))
            lines.append(sp + '    int r = %s;' % use_expr(p))
            for c in kids:
                if c['late']:
                    lines.append(sp + '    int %s = %d;' % (c['name'], 100 + c['id']))
                    lines.append(sp + '    r = r + 0 * %s;' % c['name'])
            lines.append(sp + '    return r;')
            lines.append(sp + '}')
            return lines
        return [sp + '%s%sint %s(%s) { return %d; }' % (kw, st, d['name'], params, 100 + d['id'])]
    if k == 'val':
        return [sp + '%sstatic const int %s = %d;' % (kw, d['name'], 100 + d['id'])]
    if k == 'ty':
        idkw = kw if d['vis'] != 'priv' else ''
        return [sp + '%sstruct %s { %sstatic int id() { return %d; } };' % (kw, d['name'], idkw, 100 + d['id'])]
    if k == 'ns':
        lines = [sp + 'namespace %s' % d['name'], sp + '{']
        for c in kids:
            lines += render_decl(p, c, ind + 1)
        lines.append(sp + '}')
        return lines
    if k == 'agg':
        lines = [sp + '%sstruct %s' % (kw, d['name']), sp + '{']
        for c in kids:
            lines += render_decl(p, c, ind + 1)
        if site['kind'] == 'init' and site['decl'] == d['id']:
            lines.append(sp + '    int fi = %s;' % use_expr(p))
        lines.append(sp + '};')
        return lines
    if k.startswith('ext:'):
        t = by_id(p, int(k[4:]))
        lines = [sp + '%sextension %s' % (kw, t['name']), sp + '{']
        for c in kids:
            lines += render_decl(p, c, ind + 1)
        lines.append(sp + '}')
        return lines
    raise ValueError(k)


def probe_call(p):
    site = p['site']
    d = by_id(p, site['decl'])
    if site['kind'] == 'top':
        return '%s()' % d['name']
    if site['kind'] in ('method', 'ext'):
        return 'S0.%s()' % d['name']
    if site['kind'] == 'ns':
        return 'N0.%s()' % d['name']
    if site['kind'] == 'init':
        return '0'  # handled in render_files
    raise ValueError(site)


def mod_ident(stem):
    return stem.replace('-', '_')


def render_files(p):
    """{relative path: text} for the module files."""
    out = {}
    U = p['use']['mod']
    for m in p['mods']:
        for k, f in enumerate(m['files']):
            stem = p['files'][f]['stem']
            lines = []
            if k == 0:
                if m['v2026']:
                    lines.append('#language slang 2026')
                if not m['legacy']:
                    lines.append('module %s;' % m['name'])
                for g in m['files'][1:]:
                    lines.append('__include %s;' % mod_ident(p['files'][g]['stem']))
            else:
                lines.append('implementing %s;' % m['name'])
            for i in p['imports']:
                if i['file'] == f:
                    lines.append('%simport %s;' % ('__exported ' if i['exported'] else '', p['mods'][i['target']]['name']))
            for u in p['usings']:
                if u['file'] == f:
                    lines.append('using %s;' % u['ns'])
            for d in p['decls']:
                if d['parent'] is None and d['file'] == f:
                    lines += render_decl(p, d, 0)
            if m['id'] == U and k == 0:
                kw = '' if m['legacy'] else 'public '
                if p['site']['kind'] == 'init':
                    lines.append('%sint probe() { S0 s = {}; return s.fi; }' % kw)
                else:
                    lines.append('%sint probe() { return %s; }' % (kw, probe_call(p)))
            out[stem + '.slang'] = '\n'.join(lines) + '\n'
    return out


def entry_files(p):
    um = p['mods'][p['use']['mod']]['name']
    return {
        'maini.slang': 'import %s;\nvoid main() { printf("%%d\\n", probe()); }\n' % um,
        'mainx.slang': 'import %s;\nexport __extern_cpp int main() { printf("%%d\\n", probe()); return 0; }\n' % um,
        'mainc.slang': 'import %s;\nRWStructuredBuffer<int> outBuf;\n[shader("compute")][numthreads(1,1,1)]\n'
                       'void computeMain() { outBuf[0] = probe(); }\n' % um,
    }


def write_prog(d, p, oracle=None):
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(os.path.join(d, 'src'))
    for k, v in render_files(p).items():
        open(os.path.join(d, 'src', k), 'w').write(v)
    for k, v in entry_files(p).items():
        open(os.path.join(d, 'src', k), 'w').write(v)
    open(os.path.join(d, 'prog.txt'), 'w').write(oracle_text(p))
    meta = {'prog': p}
    if oracle is None:
        oracle = run_oracle([oracle_text(p)])[p['name']]
    meta['oracle'] = oracle
    json.dump(meta, open(os.path.join(d, 'meta.json'), 'w'), indent=1)
    return meta


def cmd_gen(a):
    rng = random.Random(a.seed)
    os.makedirs(a.dir, exist_ok=True)
    progs = [gen_prog(rng, 's%dp%03d' % (a.seed, i)) for i in range(a.count)]
    orc = run_oracle([oracle_text(p) for p in progs])
    for p in progs:
        write_prog(os.path.join(a.dir, p['name']), p, orc[p['name']])
    c = collections.Counter(orc[p['name']]['C'].split(':')[0] for p in progs)
    print('generated %d programs in %s; oracle C outcomes: %s' % (len(progs), a.dir, dict(c)))


# ============================================================== runners

def sh(cmd, timeout=60, env=ENV, cwd=None):
    t0 = time.time()
    try:
        r = subprocess.run(cmd, capture_output=True, timeout=timeout, env=env, cwd=cwd)
        return r.returncode, r.stdout.decode('utf-8', 'replace'), r.stderr.decode('utf-8', 'replace'), time.time() - t0
    except subprocess.TimeoutExpired:
        return 'timeout', '', '', time.time() - t0


def classify_diag(text):
    """The outcome class of the first error in a compiler's output."""
    for m in re.finditer(r'(?:error|fatal error)\[(E\d+)\]: ([^\n]*)(?:\n --> ([^\n]*))?\n(?:[^\n]*\n){0,3}?[^\n]*\^+ ([^\n]*)?', text):
        pass
    errs = re.findall(r'error\[(E\d+)\]: ([^\n]*)', text)
    for code, msg in errs:
        if code in ('E30015', 'E30027'):
            return 'notfound'
        if code == 'E30600':
            return 'inaccessible'
        if code == 'E30016':
            return 'notcallable'
        if code == 'E39999' and 'ambiguous' in msg:
            return 'ambiguous'
        if code == 'E39999' and ('no overload' in msg or 'applicable' in msg or 'arguments to call' in msg):
            return 'noapplicable'
        if code in ('E39999', 'E40003') and 'import failed' in msg or code == 'E40003':
            continue
        return 'other:%s' % code
    if 'Assertion' in text or 'assert' in text.lower() and 'failed' in text.lower():
        return 'assert'
    return 'other:?'


def first_err(text):
    m = re.search(r'(?:error|internal error)\[E\d+\][^\n]*(?:\n --> [^\n]*)?', text)
    if m:
        return m.group(0)[:200]
    return text.strip()[-200:]


def printed(out):
    v = re.findall(r'^(-?\d+)\s*$', out, re.M)
    return int(v[0]) if v else None


def res_from(rc, out, err, run=None):
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return {'status': 'reject', 'cls': classify_diag(err + out), 'msg': first_err(err + out)}
    return {'status': 'ok'}


def stage_src(d):
    return os.path.join(d, 'src')


def r_front(d, p, env=None):
    um = p['mods'][p['use']['mod']]
    f = p['files'][um['files'][0]]['stem'] + '.slang'
    out = os.path.join(d, 'front.slang-module')
    rc, o, e, t = sh([BIN + '/slangc', f, '-o', out], cwd=stage_src(d), env=env or ENV)
    if os.path.exists(out):
        os.remove(out)
    return res_from(rc, o, e)


def r_slangi(d, p, env=None):
    rc, o, e, t = sh([BIN + '/slangi', 'maini.slang'], cwd=stage_src(d), env=env or ENV)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        r = {'status': 'reject', 'cls': classify_diag(e + o), 'msg': first_err(e + o)}
        if r['cls'].startswith('other') and not re.search(r'error\[E', e + o):
            r = {'status': 'error', 'msg': 'slangi rc=%s %s' % (rc, (e + o).strip()[-200:])}
        return r
    return {'status': 'ok', 'out': printed(o)}


def build_run_exe(cwd, entry, extra, env=None, tag='x'):
    # One executable name per runner: two runners share a directory, and macOS kills a process
    # whose binary another job overwrites.
    x = os.path.join(cwd, 'prog-%s.exe' % tag)
    rc, o, e, t = sh([BIN + '/slangc', entry, '-target', 'exe', '-o', x, '-Xgenericcpp', '-I' + REPO + '/include']
                     + extra, cwd=cwd, env=env or ENV, timeout=120)
    if rc == 'timeout':
        return {'status': 'timeout'}
    if rc != 0:
        return {'status': 'reject', 'cls': classify_diag(e + o), 'msg': first_err(e + o)}
    rc, o, e, t = sh([x], cwd=cwd, timeout=30)
    os.remove(x)
    if rc != 0:
        return {'status': 'error', 'msg': 'run rc=%s %s' % (rc, (e + o)[-200:])}
    return {'status': 'ok', 'out': printed(o)}


def r_exe(d, p, env=None):
    return build_run_exe(stage_src(d), 'mainx.slang', [], env, tag='exe')


def topo(p):
    order, seen = [], set()

    def visit(m):
        if m in seen:
            return
        seen.add(m)
        for i in p['imports']:
            if i['mod'] == m:
                visit(i['target'])
        order.append(m)
    for m in range(len(p['mods'])):
        visit(m)
    return order


def r_bin(d, p, env=None):
    """Separate compilation: each module from its own staging dir against binaries only."""
    root = os.path.join(d, 'binroute')
    shutil.rmtree(root, ignore_errors=True)
    bindir = os.path.join(root, 'bin')
    os.makedirs(bindir)
    files = render_files(p)
    res = {'status': 'ok'}
    for m in topo(p):
        mm = p['mods'][m]
        st = os.path.join(root, 'stage%d' % m)
        os.makedirs(st)
        for f in mm['files']:
            fn = p['files'][f]['stem'] + '.slang'
            open(os.path.join(st, fn), 'w').write(files[fn])
        prim = p['files'][mm['files'][0]]['stem']
        rc, o, e, t = sh([BIN + '/slangc', prim + '.slang', '-I', bindir, '-o',
                          os.path.join(bindir, prim + '.slang-module')], cwd=st, env=env or ENV)
        if rc != 0:
            r = res_from(rc, o, e)
            r['module'] = mm['name']
            shutil.rmtree(root, ignore_errors=True)
            return r
    use = os.path.join(root, 'use')
    os.makedirs(use)
    open(os.path.join(use, 'mainx.slang'), 'w').write(entry_files(p)['mainx.slang'])
    r = build_run_exe(use, 'mainx.slang', ['-I', bindir], env)
    shutil.rmtree(root, ignore_errors=True)
    return r


def r_isrc(d, p, env=None):
    root = os.path.join(d, 'isrcroute')
    shutil.rmtree(root, ignore_errors=True)
    os.makedirs(os.path.join(root, 'use'))
    shutil.copytree(stage_src(d), os.path.join(root, 'lib'))
    for k in ('mainx.slang', 'maini.slang', 'mainc.slang'):
        os.remove(os.path.join(root, 'lib', k))
    open(os.path.join(root, 'use', 'mainx.slang'), 'w').write(entry_files(p)['mainx.slang'])
    r = build_run_exe(os.path.join(root, 'use'), 'mainx.slang', ['-I', os.path.join(root, 'lib')], env)
    shutil.rmtree(root, ignore_errors=True)
    return r


def r_spirv(d, p, env=None):
    e = dict(env or ENV, SLANG_RUN_SPIRV_VALIDATION='1')
    o_ = os.path.join(d, 'out.spv')
    rc, o, er, t = sh([BIN + '/slangc', 'mainc.slang', '-target', 'spirv', '-o', o_], cwd=stage_src(d), env=e)
    if os.path.exists(o_):
        os.remove(o_)
    return res_from(rc, o, er)


def r_cmdline(d, p, env=None):
    prims = [p['files'][m['files'][0]]['stem'] + '.slang' for m in p['mods']]
    return build_run_exe(stage_src(d), 'mainx.slang', prims, env, tag='cmdline')


RUNNERS = {'front': r_front, 'slangi': r_slangi, 'exe': r_exe, 'bin': r_bin, 'isrc': r_isrc,
           'spirv': r_spirv, 'cmdline': r_cmdline}
COMPARED = ['front', 'slangi', 'exe', 'bin', 'isrc', 'spirv']


def verdict(oracle_c, res, runner):
    """agree / disagree / skip, comparing a runner's result with the compiler-model outcome."""
    tag = oracle_c.split(':')[0]
    if res['status'] == 'timeout':
        return 'timeout'
    if res['status'] == 'error':
        return 'disagree'
    if tag == 'ok':
        want = int(oracle_c.split(':')[1]) + 100
        if res['status'] != 'ok':
            return 'disagree'
        if runner in ('front', 'spirv'):
            return 'agree'
        return 'agree' if res.get('out') == want else 'disagree'
    if res['status'] == 'ok':
        return 'disagree'
    if runner == 'spirv':
        return 'agree'
    return 'agree' if res['cls'] == tag else 'disagree'


def run_one(d, runner):
    meta = json.load(open(os.path.join(d, 'meta.json')))
    p = norm(meta['prog'])
    if runner == 'cmdline' and not meta['oracle']['C'].startswith('ok'):
        return {'status': 'skip'}
    try:
        return RUNNERS[runner](d, p)
    except Exception as ex:  # a harness failure is recorded, never hidden
        return {'status': 'error', 'msg': 'harness: %r' % ex}


def cmd_run(a):
    names = sorted(n for n in os.listdir(a.dir) if os.path.exists(os.path.join(a.dir, n, 'meta.json')))
    runners = a.runners.split(',')
    resf = os.path.join(a.dir, 'results.json')
    results = json.load(open(resf)) if os.path.exists(resf) and a.resume else {}
    todo = [(n, r) for n in names for r in runners if r not in results.get(n, {})]
    t0 = time.time()
    with concurrent.futures.ThreadPoolExecutor(a.jobs) as ex:
        futs = {ex.submit(run_one, os.path.join(a.dir, n), r): (n, r) for n, r in todo}
        done = 0
        for fut in concurrent.futures.as_completed(futs):
            n, r = futs[fut]
            results.setdefault(n, {})[r] = fut.result()
            done += 1
            if done % 200 == 0:
                json.dump(results, open(resf, 'w'), indent=1)
                print('%d/%d %.0fs' % (done, len(todo), time.time() - t0), flush=True)
    json.dump(results, open(resf, 'w'), indent=1)
    cmd_report(a)


# ============================================================== shrink

def removable(p):
    """Candidate reductions of a program description."""
    site = p['site']['decl']
    keep = {site, p['use']['container']}
    s0 = [d['id'] for d in p['decls'] if d['name'] == 'S0']
    form = p['use']['form']
    if form.startswith('mem:') or p['site']['kind'] in ('method', 'ext', 'init'):
        keep |= set(s0)
    c = by_id(p, site)
    while c is not None and c['parent'] is not None:
        keep.add(c['parent'])
        c = by_id(p, c['parent'])
    out = []
    for d in p['decls']:
        if d['id'] in keep:
            continue
        q = copy.deepcopy(p)
        gone = {d['id']}
        changed = True
        while changed:
            changed = False
            for e in q['decls']:
                if e['id'] not in gone and (e['parent'] in gone or e['kind'] == 'ext:%d' % d['id']):
                    gone.add(e['id'])
                    changed = True
        if gone & keep:
            continue
        q['decls'] = [e for e in q['decls'] if e['id'] not in gone]
        out.append(q)
    for k in range(len(p['imports'])):
        q = copy.deepcopy(p)
        del q['imports'][k]
        out.append(q)
    for k in range(len(p['usings'])):
        q = copy.deepcopy(p)
        del q['usings'][k]
        out.append(q)
    for k, i in enumerate(p['imports']):
        if i['exported']:
            q = copy.deepcopy(p)
            q['imports'][k]['exported'] = False
            out.append(q)
    # move every declaration of an included file to the primary file, drop the file
    for m in p['mods']:
        for f in m['files'][1:]:
            q = copy.deepcopy(p)
            for e in q['decls']:
                if e['file'] == f:
                    e['file'] = m['files'][0]
            for i in q['imports']:
                if i['file'] == f:
                    i['file'] = m['files'][0]
            for u in q['usings']:
                if u['file'] == f:
                    u['file'] = m['files'][0]
            if q['use']['file'] == f:
                q['use']['file'] = m['files'][0]
            q['mods'][m['id']]['files'].remove(f)
            del q['files'][f if f in q['files'] else str(f)]
            out.append(q)
    for m in p['mods']:
        if m['v2026']:
            q = copy.deepcopy(p)
            q['mods'][m['id']]['v2026'] = False
            out.append(q)
    for d in p['decls']:
        if d['vis'] is not None:
            q = copy.deepcopy(p)
            for e in q['decls']:
                if e['id'] == d['id']:
                    e['vis'] = None
            out.append(q)
    return out


def norm(p):
    """JSON turns integer dict keys into strings; turn them back."""
    p['files'] = {int(k): v for k, v in p['files'].items()}
    return p


def cmd_shrink(a):
    d0 = os.path.join(a.dir, a.name)
    meta = json.load(open(os.path.join(d0, 'meta.json')))
    p = norm(meta['prog'])
    res0 = run_one(d0, a.runner)
    v0 = verdict(meta['oracle']['C'], res0, a.runner)
    if v0 != 'disagree':
        print('the program does not disagree on', a.runner, res0)
        return
    sig = (meta['oracle']['C'].split(':')[0], res0.get('status'), res0.get('cls'))
    work = os.path.join(a.dir, 'shrink', a.name)
    changed = True
    steps = 0
    while changed and steps < 200:
        changed = False
        for q in removable(p):
            steps += 1
            q['name'] = a.name + '_min'
            try:
                m = write_prog(work, q)
            except Exception:
                continue
            r = run_one(work, a.runner)
            if verdict(m['oracle']['C'], r, a.runner) == 'disagree' and \
                    (m['oracle']['C'].split(':')[0], r.get('status'), r.get('cls')) == sig:
                p = q
                changed = True
                break
    p['name'] = a.name + '_min'
    m = write_prog(work, p)
    r = run_one(work, a.runner)
    print('minimal program in', work)
    print('oracle:', m['oracle'])
    print('runner %s: %s' % (a.runner, r))
    for k, v in render_files(p).items():
        print('//// %s\n%s' % (k, v))


# ============================================================== report

def cmd_report(a):
    res = json.load(open(os.path.join(a.dir, 'results.json')))
    tot = collections.defaultdict(collections.Counter)
    docdiff = collections.Counter()
    dis = []
    obs = collections.Counter()
    for n in sorted(res):
        meta = json.load(open(os.path.join(a.dir, n, 'meta.json')))
        o = meta['oracle']
        if o['C'] != o['D']:
            why = []
            if o['C'] != o['CS']:
                why.append('import-scope')
            if o['C'] != o['CI']:
                why.append('scope-rank')
            if not why:
                why.append('private-owner')
            docdiff['+'.join(why)] += 1
        for r, x in res[n].items():
            if r == 'cmdline':
                obs[x.get('status') + ('' if x.get('status') != 'ok' else ':%s' % (x.get('out') == int(o['C'].split(':')[1]) + 100 if o['C'].startswith('ok') else '?'))] += 1
                continue
            v = verdict(o['C'], x, r)
            tot[r][v] += 1
            if v == 'disagree':
                dis.append((n, r, o['C'], x))
    print('programs: %d' % len(res))
    for r in COMPARED:
        if r in tot:
            print('  %-7s %s' % (r, dict(tot[r])))
    if obs:
        print('  cmdline (observation): %s' % dict(obs))
    print('oracle C vs D differences: %s' % dict(docdiff))
    oc = collections.Counter(json.load(open(os.path.join(a.dir, n, 'meta.json')))['oracle']['C'].split(':')[0] for n in res)
    print('oracle C outcomes: %s' % dict(oc))
    groups = collections.defaultdict(list)
    for n, r, c, x in dis:
        key = (r, c.split(':')[0], x.get('status'), x.get('cls', ''), re.sub(r'[0-9]+', 'N', x.get('msg', ''))[:80]
               if x.get('status') in ('error',) else '')
        groups[key].append(n)
    print('disagreements: %d in %d groups' % (len(dis), len(groups)))
    for k, v in sorted(groups.items(), key=lambda kv: -len(kv[1])):
        print('  %s x%d e.g. %s' % (k, len(v), ' '.join(v[:4])))
    if getattr(a, 'json', None):
        json.dump({'totals': {r: dict(c) for r, c in tot.items()}, 'disagreements': dis}, open(a.json, 'w'), indent=1)


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd', required=True)
    g = sp.add_parser('gen')
    g.add_argument('dir')
    g.add_argument('--seed', type=int, default=1)
    g.add_argument('--count', type=int, default=50)
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=4)
    r.add_argument('--runners', default='front,slangi,exe,bin,isrc,spirv,cmdline')
    r.add_argument('--resume', action='store_true')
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

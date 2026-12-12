#!/usr/bin/env python3
"""Differential harness for the Lean Slang-IR interpreter (`ir-interp`).

For every test under tests/ with a `//TEST...:INTERPRET` line it

1. produces the IR that slangi's bytecode generator consumes:
       slangc <test> -target slangvm -entry <E> -stage dispatch -o <tmp>.vm \
              -dump-ir-after checkUnevaluableConstExprInsts        (dump on stderr)
   This is the same compilation slangi does (tools/slangi/main.cpp:42-97: target
   SLANG_HOST_VM, stage SLANG_STAGE_DISPATCH, no compiler options), and
   `checkUnevaluableConstExprInsts` is the last pass before `emitVMByteCodeForEntryPoints`
   (source/slang/slang-emit.cpp:1981-1993).
2. runs slangi exactly as slang-test does (tools/slang-test/slang-test-main.cpp:3995-4045:
   `-entry` is passed to slangi, every other test argument goes after the file and becomes
   the program's argv), but without `-disasm`, so stdout is the program's output only;
3. runs `ir-interp` on the dump;
4. compares ir-interp with slangi (stdout and exit code), and both with the test's own
   FileCheck lines (a small FileCheck: CHECK, -NEXT, -SAME, -NOT, -DAG, -LABEL, -EMPTY,
   {{regex}}, [[VAR:regex]]/[[VAR]]), applied to the same composite text slang-test checks
   ("result code = N\\nstandard error = {...}\\nstandard output = {...}").

With --passes it dumps the IR after every pass of the slangvm pipeline (`-dump-ir`), runs
ir-interp on each section, and lists each section whose output differs from slangi's.

With --cpu it does the same census for CPU `COMPARE_COMPUTE` tests, consuming
    slangc <test> -target cpp -entry computeMain -stage compute -o <tmp>.cpp \
           -dump-ir-after generateAnyValueMarshallingFunctions
(the pass after which the slangvm pipeline returns, slang-emit.cpp:1976-1993), and reports
only whether ir-interp can run them; it has no buffer model yet.

Usage:
  python3 tools/ir_diff.py --repo .. --interp .lake/build/bin/ir-interp --work DIR [--jobs N]
         [--cpu] [--only SUBSTRING] [--json OUT]
"""
import argparse
import collections
import concurrent.futures as cf
import json
import os
import re
import subprocess
import sys

TEST_RE = re.compile(r'^//TEST(\([^)]*\))?:INTERPRET(\(([^)]*)\))?:(.*)$')
CPU_RE = re.compile(r'^//TEST(\([^)]*\))?:COMPARE_COMPUTE(_EX)?(\(([^)]*)\))?:(.*)$')


def run(cmd, timeout=120, cwd=None):
    try:
        p = subprocess.run(cmd, capture_output=True, timeout=timeout, cwd=cwd)
        return p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace')
    except subprocess.TimeoutExpired:
        return 'timeout', '', ''


# ---------------------------------------------------------------- mini FileCheck

def pattern_to_regex(pat, env):
    out = []
    i = 0
    while i < len(pat):
        if pat.startswith('{{', i):
            j = pat.index('}}', i + 2)
            out.append('(?:' + pat[i + 2:j] + ')')
            i = j + 2
        elif pat.startswith('[[', i):
            j = pat.index(']]', i + 2)
            body = pat[i + 2:j]
            if ':' in body:
                name, rx = body.split(':', 1)
                out.append('(?P<%s>%s)' % (name, rx))
            else:
                out.append(re.escape(env.get(body, '\0<undefined>')))
            i = j + 2
        elif pat[i] in ' \t':
            j = i
            while j < len(pat) and pat[j] in ' \t':
                j += 1
            out.append('[ \t]+')
            i = j
        else:
            out.append(re.escape(pat[i]))
            i += 1
    return ''.join(out)


def parse_checks(src, prefix):
    rx = re.compile(r'(?:^|[^A-Za-z0-9_-])' + re.escape(prefix) +
                    r'(-NEXT|-SAME|-NOT|-DAG|-LABEL|-EMPTY|-COUNT-\d+)?:(.*)$')
    checks = []
    for line in src.splitlines():
        m = rx.search(line)
        if m:
            kind = (m.group(1) or '')[1:] or 'CHECK'
            if kind.startswith('COUNT-'):
                checks += [('CHECK', m.group(2).strip())] * int(kind[6:])
            else:
                checks.append((kind, m.group(2).strip()))
    return checks


def filecheck(text, checks):
    """Return None on success, else a message."""
    if not checks:
        return 'no check lines'
    lines = text.split('\n')
    env = {}
    pos = (0, 0)          # (line, col) after the last match
    last_line = -1
    pending_not = []
    dag_group = []

    def search(pat, start, only_line=None):
        rx = re.compile(pattern_to_regex(pat, env))
        ln, col = start
        rng = [only_line] if only_line is not None else range(ln, len(lines))
        for k in rng:
            if k >= len(lines):
                return None
            c0 = col if k == ln else 0
            m = rx.search(lines[k], c0)
            if m:
                return k, m
        return None

    def flush_dag():
        nonlocal pos, last_line
        if not dag_group:
            return None
        start = pos
        best = pos
        for pat in dag_group:
            r = search(pat, start)
            if r is None:
                return 'CHECK-DAG not found: ' + pat
            k, m = r
            env.update({kk: vv for kk, vv in m.groupdict().items() if vv is not None})
            if (k, m.end()) > best:
                best = (k, m.end())
        pos = best
        last_line = best[0]
        dag_group.clear()
        return None

    def check_nots(end):
        for pat in pending_not:
            r = search(pat, pos)
            if r is not None and (r[0], r[1].start()) < end:
                return 'CHECK-NOT matched: ' + pat
        pending_not.clear()
        return None

    for kind, pat in checks:
        if kind == 'DAG':
            dag_group.append(pat)
            continue
        err = flush_dag()
        if err:
            return err
        if kind == 'NOT':
            pending_not.append(pat)
            continue
        if kind in ('CHECK', 'LABEL'):
            r = search(pat, pos)
        elif kind == 'NEXT':
            r = search(pat, (last_line + 1, 0), only_line=last_line + 1)
        elif kind == 'SAME':
            r = search(pat, pos, only_line=last_line)
        elif kind == 'EMPTY':
            k = last_line + 1
            if k < len(lines) and lines[k] == '':
                last_line = k
                pos = (k + 1, 0)
                continue
            return 'CHECK-EMPTY failed'
        if r is None:
            return '%s not found: %s' % (kind, pat)
        k, m = r
        err = check_nots((k, m.start()))
        if err:
            return err
        env.update({kk: vv for kk, vv in m.groupdict().items() if vv is not None})
        pos = (k, m.end())
        last_line = k
    err = flush_dag()
    if err:
        return err
    return check_nots((len(lines), 0))


def composite(rc, stdout, stderr):
    return 'result code = %s\nstandard error = {\n%s}\nstandard output = {\n%s}\n' % (rc, stderr, stdout)


# ---------------------------------------------------------------- per-test work

def interp_status(stderr):
    notes = [l[len('IR-INTERP-NOTE: '):] for l in stderr.splitlines() if l.startswith('IR-INTERP-NOTE: ')]
    status = [l for l in stderr.splitlines() if l.startswith('IR-INTERP: ')]
    status = status[-1][len('IR-INTERP: '):] if status else 'crash: ' + stderr[-300:]
    return status, notes


def blocker_key(status):
    """Normalise an error message into a histogram key."""
    s = status
    s = re.sub(r'%[A-Za-z0-9_]+', '%X', s)
    s = re.sub(r'\b\d+\b', 'N', s)
    s = re.sub(r'at token N: .*', '', s)
    return s.strip()


def do_interpret_test(path, args):
    repo, interp, work = args.repo, args.interp, args.work
    rel = os.path.relpath(path, repo)
    src = open(path, encoding='utf-8', errors='replace').read()
    m = None
    for line in src.splitlines():
        m = TEST_RE.match(line)
        if m:
            break
    opts = dict(kv.split('=', 1) for kv in (m.group(3) or '').split(',') if '=' in kv)
    targs = m.group(4).split()
    entry = 'main'
    slangi_cmd = [os.path.join(repo, 'build/Debug/bin/slangi')]
    rest = []
    i = 0
    while i < len(targs):
        if targs[i] == '-entry' and i + 1 < len(targs):
            entry = targs[i + 1]
            slangi_cmd += ['-entry', entry]
            i += 2
        elif targs[i] == '-disasm':
            i += 1
        else:
            rest.append(targs[i])
            i += 1
    slangi_cmd += [rel] + rest
    stem = os.path.join(work, rel.replace('/', '_'))
    dump = stem + '.ir'
    rc, out, err = run([os.path.join(repo, 'build/Debug/bin/slangc'), rel, '-target', 'slangvm',
                        '-entry', entry, '-stage', 'dispatch', '-o', stem + '.vm',
                        '-dump-ir-after', 'checkUnevaluableConstExprInsts'], cwd=repo)
    with open(dump, 'w') as f:
        f.write(err)
    r = {'test': rel, 'slangc_rc': rc, 'expected_rc': int(opts.get('exit-code', '0')),
         'prefix': opts.get('filecheck'), 'disasm': '-disasm' in targs}
    src_rc, s_out, s_err = run(slangi_cmd, cwd=repo)
    r['slangi_rc'] = src_rc
    r['slangi_out'] = s_out
    r['slangi_err'] = s_err
    checks = parse_checks(src, r['prefix']) if r['prefix'] else []
    if r['disasm']:
        r['slangi_vs_expect'] = 'n/a (-disasm test)'
    else:
        e = filecheck(composite(src_rc, s_out, s_err), checks)
        r['slangi_vs_expect'] = 'pass' if e is None else 'FAIL: ' + e
    rf = re.search(r'-render-features?\s+(\S+)', line)
    if rc != 0 and rf:
        # render-test skips a test whose render features the device lacks
        # (render-test-main.cpp, `-render-feature`); the CPU device has none of these.
        r['category'] = 'n/a: needs render feature ' + rf.group(1)
        return r
    if rc != 0:
        r['category'] = 'no IR (slangc failed)'
        r['interp_status'] = ''
        return r
    argv = []
    for a in [rel] + rest:
        argv += ['--arg', a]
    i_rc, i_out, i_err = run([interp, dump] + argv, timeout=300)
    status, notes = interp_status(i_err)
    if any(n.startswith('LoadFromUninitializedMemory') for n in notes):
        _, o2, e2 = run([interp, dump, '--uninit-ones'] + argv, timeout=300)
        r['uninit_sensitive'] = (o2 != i_out) or (interp_status(e2)[0] != status)
    r['interp_status'] = status
    r['interp_out'] = i_out
    r['notes'] = notes
    if status.startswith('ok'):
        exitv = int(status.split('exit=')[1])
        exit8 = exitv & 0xFF
        same_out = i_out == s_out
        same_rc = isinstance(src_rc, int) and (src_rc & 0xFF) == exit8
        r['category'] = 'agree' if (same_out and same_rc) else 'disagree'
        if not r['disasm']:
            e = filecheck(composite(exit8, i_out, ''), checks)
            r['interp_vs_expect'] = 'pass' if e is None else 'FAIL: ' + e
    elif status.startswith('error undefined behaviour'):
        r['category'] = 'interp stopped: undefined behaviour'
    else:
        r['category'] = 'not yet runnable'
        r['blocker'] = blocker_key(status)
    return r


# ---------------------------------------------------------------- CPU compute tests

CPU_PASS = 'checkUnevaluableConstExprInsts'


def targets_include_cpu(value):
    """`targets=` selection (tools/slang-test/test-target-util.cpp:106-180): `+`-separated
    tokens, each `all`, `all-a-b` (all but a, b) or a label."""
    for tok in value.split('+'):
        tok = tok.strip()
        if tok == 'all' or tok == 'cpu':
            return True
        if tok.startswith('all-') and 'cpu' not in tok[4:].split('-'):
            return True
    return False


def is_cpu_line(line):
    m = CPU_RE.match(line)
    if not m:
        return False
    opts = dict(kv.strip().split('=', 1) for kv in (m.group(4) or '').split(',') if '=' in kv)
    if 'targets' in opts:
        return targets_include_cpu(opts['targets'])
    return '-cpu' in m.group(5).split()


def all_test_lines(src):
    """Every `//TEST...:` line of a file, in order (slang-test numbers expected files by it)."""
    return [l for l in src.splitlines() if re.match(r'^//TEST(\([^)]*\))?:', l)]


def parse_cpu_line(line):
    """Read one COMPARE_COMPUTE line the way slang-test and render-test do: options in
    parentheses (filecheck-buffer), render-test arguments after the colon. Arguments that
    render-test hands to the Slang compiler (-xslang/-compile-arg X, -Xslang X, -Xslang... -X.)
    are collected in `slang`; slang-test adds -DTARGETS_CPU for a `targets=` line
    (slang-test-main.cpp:5371-5376)."""
    m = CPU_RE.match(line)
    opts = dict(kv.strip().split('=', 1) for kv in (m.group(4) or '').split(',') if '=' in kv)
    targs = m.group(5).split()
    r = {'entry': 'computeMain', 'dispatch': [1, 1, 1], 'typed': False, 'slang': [],
         'prefix': opts.get('filecheck-buffer'), 'ex': bool(m.group(2))}
    if 'targets' in opts:
        r['slang'].append('-DTARGETS_CPU')
    i = 0
    while i < len(targs):
        a = targs[i]
        if a in ('-xslang', '-compile-arg', '-Xslang') and i + 1 < len(targs):
            r['slang'].append(targs[i + 1]); i += 2
        elif a == '-Xslang...':
            i += 1
            while i < len(targs) and targs[i] != '-X.':
                r['slang'].append(targs[i]); i += 1
            i += 1
        elif a == '-entry' and i + 1 < len(targs):
            r['entry'] = targs[i + 1]; i += 2
        elif a == '-compute-dispatch' and i + 1 < len(targs):
            r['dispatch'] = [int(x) for x in targs[i + 1].split(',')]; i += 2
        elif a == '-output-using-type':
            r['typed'] = True; i += 1
        elif a == '-profile' and i + 1 < len(targs):
            r['slang'] += ['-profile', targs[i + 1]]; i += 2
        else:
            i += 1
    return r


def data_words(body):
    """`data=[...]` items as render-test stores them (shader-input-layout.cpp:253-305): an
    integer is a uint32 (negated as -int32), a half literal is binary16 bits in a word, any
    other number is a float32's bits."""
    import struct
    words = []
    raw = body.replace(',', ' ').split()
    toks = []
    for t in raw:
        if toks and toks[-1] == '-':
            toks[-1] = '-' + t
        else:
            toks.append(t)
    for t in toks:
        neg = t.startswith('-')
        if neg:
            t = t[1:]
        tl = t.lower()
        if re.fullmatch(r'0x[0-9a-f]+u?|[0-9]+u?', tl):
            v = int(tl.rstrip('u'), 0) & 0xffffffff
            if neg:
                v = (-v) & 0xffffffff
            words.append(v)
        elif tl.endswith('h'):
            f = float(tl[:-1]) * (-1 if neg else 1)
            words.append(struct.unpack('<H', struct.pack('<e', f))[0])
        else:
            f = float(tl.rstrip('f')) * (-1 if neg else 1)
            words.append(struct.unpack('<I', struct.pack('<f', f))[0])
    return words


def parse_test_inputs(src):
    """TEST_INPUT lines -> list of entries {kind, name, out, words, stride, count} or
    {kind: 'unsupported: ...'}. Only the forms the CPU tests use for buffers and uniform data
    are modelled; everything else is reported."""
    entries = []
    for line in src.splitlines():
        t = line.strip()
        if not t.startswith('//'):
            continue
        t = t.lstrip('/').strip()
        if not t.startswith('TEST_INPUT:'):
            continue
        t = t[len('TEST_INPUT:'):].strip().rstrip(';').strip()
        e = {'name': None, 'out': False}
        m = re.match(r'set\s+([\w.\[\]]+)\s*=\s*(out\s+)?(.*)$', t)
        if m:
            e['name'] = m.group(1)
            e['out'] = bool(m.group(2))
            t = m.group(3)
            binding = ''
        else:
            depth = 0
            cut = len(t)
            for k, ch in enumerate(t):
                if ch in '([':
                    depth += 1
                elif ch in ')]':
                    depth -= 1
                elif ch == ':' and depth == 0:
                    cut = k
                    break
            binding = t[cut + 1:]
            t = t[:cut]
            if re.search(r'(^|[\s,])out([\s,]|$)', binding):
                e['out'] = True
            nm = re.search(r'name\s*=?\s*([\w.\[\]]+)', binding)
            if nm:
                e['name'] = nm.group(1)
        # The value is `kind[(options)]`; render-test ignores text after it that is not a
        # `:`-introduced binding list (shader-input-layout.cpp:955-990), e.g. `ubuffer(...),name=x`
        # binds by position.
        # `set NAME = 8` or `set NAME = {1.0, 2.0}`: a numeric literal or a flat brace list of
        # them is uniform data; each item is one 32-bit word, an int as uint32 (negated as
        # -int32) and a float as float32 bits (shader-input-layout.cpp:527-560), written at
        # NAME without conversion (render-test-main.cpp:373 assignData).
        nv = re.match(r'^\{?\s*(-?\s*[\d.eE+]+(\s*,\s*-?\s*[\d.eE+]+)*)\s*\}?$', t) if m else None
        if nv and (t.startswith('{') == t.endswith('}')):
            try:
                e['words'] = data_words(nv.group(1).replace(',', ' '))
                e['kind'] = 'uniform'
                entries.append(e)
                continue
            except ValueError:
                pass
        mt = re.match(r'(\w+)\s*', t)
        if mt and t[mt.end():mt.end() + 1] == '(':
            depth, k0 = 0, mt.end()
            for k in range(k0, len(t)):
                depth += {'(': 1, ')': -1}.get(t[k], 0)
                if depth == 0:
                    t = t[:k + 1]
                    break
        elif mt:
            t = mt.group(1)
        km = re.match(r'(\w+)\s*(\((.*)\))?\s*$', t, re.S)
        kind = km.group(1) if km else t.split('(')[0].strip()
        if kind in ('type_conformance', 'entryPointSpecializationArg', 'globalSpecializationArg',
                    'type', 'global_type', 'entryPointExistentialType', 'globalExistentialType',
                    'render_targets', 'begin_array', 'end'):
            # Not a field of the root object (shader-input-layout.cpp:1036-1066), so it does
            # not take a position.
            entries.append({'kind': 'note: ' + kind})
            continue
        if kind not in ('ubuffer', 'cbuffer', 'uniform') or not km:
            entries.append(dict(e, kind='unsupported: ' + kind))
            continue
        body = km.group(3) or ''
        e['kind'] = kind
        if 'random' in body or 'format' in body:
            entries.append(dict(e, kind='unsupported: %s(random/format)' % kind))
            continue
        dm = re.search(r'data\s*=\s*\[([^\]]*)\]', body)
        try:
            e['words'] = data_words(dm.group(1)) if dm else []
        except ValueError:
            entries.append(dict(e, kind='unsupported: %s(data item)' % kind))
            continue
        sm = re.search(r'stride\s*=\s*(\d+)', body)
        e['stride'] = int(sm.group(1)) if sm else 0
        cm = re.search(r'count\s*=\s*(\d+)', body)
        e['count'] = int(cm.group(1)) if cm else 0
        if e['stride'] in (1, 2):
            per = 4 // e['stride']
            bits = 8 * e['stride']
            packed = []
            for k in range(0, len(e['words']), per):
                w = 0
                for j, v in enumerate(e['words'][k:k + per]):
                    w |= (v & ((1 << bits) - 1)) << (j * bits)
                packed.append(w)
            e['words'] = packed
        entries.append(e)
    return entries


def bind_spec(line_opts, entries):
    """The binding file ir-interp reads with --compute."""
    out = ['dispatch %d %d %d' % tuple(line_opts['dispatch']), 'typed %d' % int(line_opts['typed'])]
    for e in entries:
        if e['kind'].startswith('note'):
            out.append('note ' + e['kind'][len('note: '):])
            continue
        if e['kind'].startswith('unsupported'):
            out.append('unsupported %s %d %s' % (e.get('name') or '-', int(e.get('out', False)),
                                                e['kind'][len('unsupported: '):]))
            continue
        name = e['name'] or '-'
        if e['kind'] == 'ubuffer':
            size = max(4 * len(e['words']), e['count'] * e['stride'])
            size = (size + 3) // 4 * 4
            words = e['words'] + [0] * (size // 4 - len(e['words']))
            out.append('buffer %s %d %d %s' % (name, int(e['out']), e['stride'], ' '.join(map(str, words))))
        else:
            out.append('uniform %s %d %s' % (name, int(e['out']), ' '.join(map(str, e['words']))))
    return '\n'.join(out) + '\n'


def read_expected(path, src, line):
    """The expected file of a test line (slang-test-main.cpp:216-245)."""
    idx = all_test_lines(src).index(line) if line in all_test_lines(src) else 0
    cands = ([path + '.%d.expected.txt' % idx] if idx else []) + [path + '.expected.txt']
    for c in cands:
        if os.path.exists(c):
            return c, open(c, errors='replace').read()
    return None, None


def compare_with_type(actual, ref, thr=0.0001):
    """slang-test's _compareWithType (slang-test-main.cpp:5241-5317)."""
    def lines(s):
        ls = s.splitlines()
        while ls and not ls[-1].strip():
            ls.pop()
        return ls
    la, lr = lines(actual), lines(ref)
    if len(lr) < len(la):
        la = la[:len(lr)]
    if len(la) != len(lr):
        return 'line count %d vs expected %d' % (len(la), len(lr))
    isfloat = False
    for k, (a, e) in enumerate(zip(la, lr)):
        if a.startswith('type:'):
            if a != e:
                return 'line %d: %r vs %r' % (k + 1, a, e)
            isfloat = a.split(':', 1)[1].strip() in ('half', 'float', 'double', 'bfloat16', 'float_e4m3', 'float_e5m2')
            continue
        if isfloat:
            def num(x):
                mm = re.match(r'\s*[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?|\s*[-+]?(inf|nan)', x, re.I)
                try:
                    return float(mm.group(0)) if mm else 0.0
                except ValueError:
                    return 0.0
            x, y = num(a), num(e)
            # Math::AreNearlyEqual (source/core/slang-math.h)
            if not (x == y or abs(x - y) <= thr * max(abs(x), abs(y), 1.0) or (x != x and y != y)):
                return 'line %d: %r vs %r' % (k + 1, a, e)
        elif a.strip() != e.strip():
            return 'line %d: %r vs %r' % (k + 1, a, e)
    return None


def do_cpu_test(item, args):
    path, line = item
    repo, interp, work = args.repo, args.interp, args.work
    rel = os.path.relpath(path, repo)
    src = open(path, encoding='utf-8', errors='replace').read()
    lo = parse_cpu_line(line)
    idx = all_test_lines(src).index(line)
    stem = os.path.join(work, 'cpu_' + rel.replace('/', '_') + '.%d' % idx)
    # render-test links the TEST_INPUT type conformances into the program
    # (tools/render-test/slang-support.cpp:525-540, 810-816); slangc's -conformance does the same.
    conf = []
    for l in src.splitlines():
        cm = re.match(r'^\s*//+\s*TEST_INPUT:\s*type_conformance\s+([\w<>,:\s]+?)\s*:\s*([\w<>]+)\s*(=\s*(\d+))?\s*$', l)
        if cm:
            conf += ['-conformance', '%s:%s%s' % (cm.group(1).strip(), cm.group(2), '=' + cm.group(4) if cm.group(4) else '')]
    # render-test's session default matrix layout is row-major (SessionDesc, include/slang.h:4608)
    # unless the test passes -matrix-layout-column-major (render-test-main.cpp:2109-2119);
    # slangc's default is column-major, so we pass the row-major option explicitly.
    ml = [] if any(a.startswith('-matrix-layout') for a in lo['slang']) else ['-matrix-layout-row-major']
    cmd = [os.path.join(repo, 'build/Debug/bin/slangc'), rel, '-target', 'cpp', '-entry', lo['entry'],
           '-stage', 'compute'] + ml + lo['slang'] + conf + ['-o', stem + '.cpp', '-dump-ir-after', CPU_PASS]
    rc, out, err = run(cmd, cwd=repo)
    with open(stem + '.ir', 'w') as f:
        f.write(err)
    r = {'test': rel, 'line': idx, 'slangc_rc': rc, 'cmd': ' '.join(cmd[1:])}
    rf = re.search(r'-render-features?\s+(\S+)', line)
    if rc != 0 and rf:
        # render-test skips a test whose render features the device lacks
        # (render-test-main.cpp, `-render-feature`); the CPU device has none of these.
        r['category'] = 'n/a: needs render feature ' + rf.group(1)
        return r
    if rc != 0:
        r['category'] = 'no IR (slangc failed)'
        r['blocker'] = 'slangc: ' + (re.findall(r'error[^\n]*', err) or ['rc %s' % rc])[0][:100]
        return r
    entries = parse_test_inputs(src)
    with open(stem + '.bind', 'w') as f:
        f.write(bind_spec(lo, entries))
    base = [interp, stem + '.ir', '--compute', stem + '.bind']
    i_rc, i_out, i_err = run(base, timeout=600)
    status, notes = interp_status(i_err)
    if status.startswith('error undefined behaviour') and 'uninitialized' in status:
        # The program reads a variable before writing it. The spec allows an arbitrary result
        # there (declarations.md:105-107); run with the value read being zero and all-ones
        # and keep the run only if the output does not depend on it.
        _, o0, e0 = run(base + ['--undef-reads', 'zero'], timeout=600)
        _, o1, e1 = run(base + ['--undef-reads', 'ones'], timeout=600)
        s0, n0 = interp_status(e0)
        s1, _ = interp_status(e1)
        r['ub_status'] = status
        if s0.startswith('ok') and s1.startswith('ok') and o0 == o1:
            i_out, status, notes = o0, s0, n0
            r['reads_uninitialized'] = 'output independent of the value read'
        else:
            r['reads_uninitialized'] = 'output depends on the value read' if (s0.startswith('ok') and s1.startswith('ok')) else 'still blocked: ' + s0
    if any(n.startswith('LoadFromUninitializedMemory') for n in notes):
        _, o2, e2 = run(base + ['--uninit-ones'], timeout=600)
        r['uninit_sensitive'] = (o2 != i_out) or (interp_status(e2)[0] != status)
    r['interp_status'] = status
    r['notes'] = notes
    with open(stem + '.out', 'w') as f:
        f.write(i_out)
    if not status.startswith('ok'):
        if status.startswith('error undefined behaviour'):
            r['category'] = 'stopped: undefined behaviour'
        else:
            r['category'] = 'blocked'
        r['blocker'] = blocker_key(status)
        return r
    if lo['prefix']:
        e = filecheck(i_out, parse_checks(src, lo['prefix']))
        r['oracle'] = 'filecheck-buffer=' + lo['prefix']
    else:
        ep, exp = read_expected(path, src, line)
        if exp is None:
            r['category'] = 'run, no stored expectation'
            return r
        r['oracle'] = os.path.relpath(ep, repo)
        e = compare_with_type(i_out, exp)
    r['category'] = 'run, equal to stored expectation' if e is None else 'run, different'
    if e is not None:
        r['diff'] = e
        # Retry with the float literals recovered from the emitted C++, to separate differences
        # caused by the dump's six-digit literals from real ones.
        try:
            ir2, nrep = recover_float_literals(open(stem + '.ir').read(), open(stem + '.cpp').read())
        except OSError:
            nrep = 0
        if nrep:
            with open(stem + '.rec.ir', 'w') as f:
                f.write(ir2)
            _, o2, e2 = run([interp, stem + '.rec.ir', '--compute', stem + '.bind'], timeout=600)
            s2, _ = interp_status(e2)
            if s2.startswith('ok'):
                ee = filecheck(o2, parse_checks(src, lo['prefix'])) if lo['prefix'] else compare_with_type(o2, read_expected(path, src, line)[1])
                if ee is None:
                    r['category'] = 'run, equal after recovering float literals'
                    r['recovered_literals'] = nrep
    return r


FLOAT_LIT_IR = re.compile(r'(?<![\w.%])(-?(?:\d+\.?\d*(?:e[-+]?\d+)?|inf|nan)) : (Float|Double|Half)\b')
FLOAT_LIT_CPP = re.compile(r'(?<![\w.])(-?\d+\.\d+(?:e[-+]?\d+)?)(f?)(?![\w.])')


def recover_float_literals(ir_text, cpp_text):
    """The IR dump prints float literals with `%g` (six significant digits; slang-ir.cpp:8437,
    slang-string.h:549). The emitted C++ prints them with enough digits to round-trip, with an
    `f` suffix on a float and none on a double. Replace each IR literal whose `%g` text matches
    exactly one distinct C++ literal of its own type by that literal (a half matches either).
    Returns the new text and the number of replacements."""
    cands = collections.defaultdict(set)
    for m in FLOAT_LIT_CPP.finditer(cpp_text):
        t, kind = m.group(1), ('Float' if m.group(2) else 'Double')
        g = '%g' % float(t)
        cands[(g, kind)].add(t)
        cands[(g, 'Half')].add(t)
    n = 0

    def sub(m):
        nonlocal n
        t, ty = m.group(1), m.group(2)
        c = cands.get((t, ty))
        if c and len(c) == 1:
            full = next(iter(c))
            if full != t:
                n += 1
                return '%s : %s' % (full, ty)
        return m.group(0)
    return FLOAT_LIT_IR.sub(sub, ir_text), n


def find_cpu_lines(repo):
    found = []
    for root, _, files in os.walk(os.path.join(repo, 'tests')):
        for f in files:
            if f.endswith('.slang'):
                p = os.path.join(root, f)
                with open(p, encoding='utf-8', errors='replace') as fh:
                    for l in fh:
                        l = l.rstrip('\n')
                        if is_cpu_line(l):
                            found.append((p, l))
    return sorted(found)


def split_dump(text):
    """Split a full `-dump-ir` log into (header, body) sections (`### NAME:` ... `###`)."""
    sections = []
    cur = None
    for line in text.split('\n'):
        if line.startswith('### ') and line.rstrip().endswith(':'):
            cur = [line[4:].rstrip()[:-1], []]
        elif line.rstrip() == '###':
            if cur is not None:
                sections.append((cur[0], '\n'.join(cur[1])))
            cur = None
        elif cur is not None:
            cur[1].append(line)
    return sections


def do_passes_test(path, args):
    """Run ir-interp on the IR after every pass of the slangvm pipeline and report every pass
    whose output differs from slangi's (translation validation against the Lean semantics)."""
    repo, interp, work = args.repo, args.interp, args.work
    rel = os.path.relpath(path, repo)
    src = open(path, encoding='utf-8', errors='replace').read()
    m = None
    for line in src.splitlines():
        m = TEST_RE.match(line)
        if m:
            break
    targs = m.group(4).split()
    entry = 'main'
    rest = []
    i = 0
    while i < len(targs):
        if targs[i] == '-entry' and i + 1 < len(targs):
            entry = targs[i + 1]
            i += 2
        elif targs[i] == '-disasm':
            i += 1
        else:
            rest.append(targs[i])
            i += 1
    stem = os.path.join(work, rel.replace('/', '_'))
    rc, out, err = run([os.path.join(repo, 'build/Debug/bin/slangc'), rel, '-target', 'slangvm',
                        '-entry', entry, '-stage', 'dispatch', '-o', stem + '.vm', '-dump-ir'], cwd=repo)
    r = {'test': rel, 'slangc_rc': rc, 'passes': []}
    if rc != 0:
        return r
    s_rc, s_out, _ = run([os.path.join(repo, 'build/Debug/bin/slangi')] +
                         (['-entry', entry] if entry != 'main' else []) + [rel] + rest, cwd=repo)
    r['slangi_out'] = s_out
    argv = []
    for a in [rel] + rest:
        argv += ['--arg', a]
    for k, (name, body) in enumerate(split_dump(err)):
        f = '%s.pass%02d.ir' % (stem, k)
        with open(f, 'w') as fh:
            fh.write(body)
        i_rc, i_out, i_err = run([interp, f] + argv, timeout=300)
        status, notes = interp_status(i_err)
        r['passes'].append({'k': k, 'pass': name, 'status': status, 'same_as_slangi': i_out == s_out,
                            'out': i_out if i_out != s_out else None, 'notes': notes})
    return r


def report_passes(results):
    print('## per-pass runs (slangvm pipeline, every pass)')
    total = sum(len(r['passes']) for r in results)
    ok = [p for r in results for p in r['passes'] if p['status'].startswith('ok')]
    print('  sections: %d, runnable: %d, runnable and equal to slangi: %d' %
          (total, len(ok), sum(1 for p in ok if p['same_as_slangi'])))
    first = collections.Counter()
    for r in results:
        for p in r['passes']:
            if p['status'].startswith('ok'):
                first[p['pass']] += 1
                break
    print('\n## first pass at which each test becomes runnable')
    for k, v in first.most_common():
        print('  %3d  %s' % (v, k))
    print('\n## runnable sections whose output differs from slangi')
    for r in results:
        for p in r['passes']:
            if p['status'].startswith('ok') and not p['same_as_slangi']:
                print('  %s | #%d %s | notes: %s' % (r['test'], p['k'], p['pass'], sorted(set(p['notes']))[:3]))
    blockers = collections.Counter()
    for r in results:
        for p in r['passes']:
            if not p['status'].startswith('ok'):
                blockers[blocker_key(p['status'])] += 1
    print('\n## blockers over all sections')
    for k, v in blockers.most_common(25):
        print('  %4d  %s' % (v, k))


def find_tests(repo, rx, cpu=False):
    found = []
    for root, _, files in os.walk(os.path.join(repo, 'tests')):
        for f in files:
            if not f.endswith('.slang'):
                continue
            p = os.path.join(root, f)
            try:
                with open(p, encoding='utf-8', errors='replace') as fh:
                    for line in fh:
                        m = rx.match(line.rstrip('\n'))
                        if m and (not cpu or re.search(r'targets=[^,)]*\bcpu\b|(^|\s)-cpu(\s|$)', line)):
                            found.append(p)
                            break
            except OSError:
                pass
    return sorted(found)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--repo', required=True)
    ap.add_argument('--interp', required=True)
    ap.add_argument('--work', required=True)
    ap.add_argument('--jobs', type=int, default=8)
    ap.add_argument('--cpu', action='store_true')
    ap.add_argument('--passes', action='store_true',
                    help='run ir-interp after every pass of the slangvm pipeline')
    ap.add_argument('--only')
    ap.add_argument('--json')
    args = ap.parse_args()
    args.repo = os.path.abspath(args.repo)
    args.interp = os.path.abspath(args.interp)
    os.makedirs(args.work, exist_ok=True)
    tests = find_cpu_lines(args.repo) if args.cpu else find_tests(args.repo, TEST_RE)
    if args.only:
        tests = [t for t in tests if args.only in (t[0] if args.cpu else t)]
    fn = do_cpu_test if args.cpu else (do_passes_test if args.passes else do_interpret_test)
    with cf.ThreadPoolExecutor(args.jobs) as ex:
        results = list(ex.map(lambda t: fn(t, args), tests))
    if args.json:
        with open(args.json, 'w') as f:
            json.dump(results, f, indent=1)
    if args.passes:
        report_passes(results)
        return
    cats = collections.Counter(r['category'] for r in results)
    print('## %s tests: %d' % ('CPU COMPARE_COMPUTE' if args.cpu else 'INTERPRET', len(results)))
    for k, v in cats.most_common():
        print('  %-45s %d' % (k, v))
    blockers = collections.Counter(r['blocker'] for r in results if r.get('blocker'))
    print('\n## first blocker per not-yet-runnable test')
    for k, v in blockers.most_common():
        print('  %3d  %s' % (v, k))
    if args.cpu:
        print('\n## equal only after recovering float literals from the emitted C++')
        for r in results:
            if r['category'] == 'run, equal after recovering float literals':
                print('  ', r['test'], 'line', r['line'], '| first run:', r['diff'][:120])
        print('\n## run, different from the stored expectation')
        for r in results:
            if r['category'] == 'run, different':
                print('  ', r['test'], 'line', r['line'], '|', r['oracle'], '|', r['diff'][:200])
        print('\n## stopped on undefined behaviour')
        for r in results:
            if r['category'].startswith('stopped'):
                print('  ', r['test'], 'line', r['line'], '|', r['interp_status'])
        print('\n## reads of uninitialized variables (rerun with zero / all-ones)')
        for r in results:
            if r.get('reads_uninitialized'):
                print('  ', r['test'], 'line', r['line'], '|', r['reads_uninitialized'], '|', r['category'])
        print('\n## outputs that change when LoadFromUninitializedMemory yields all-ones instead of 0')
        for r in results:
            if r.get('uninit_sensitive'):
                print('  ', r['test'], 'line', r['line'])
        notes = collections.Counter(blocker_key(n) for r in results for n in r.get('notes', []))
        print('\n## unspecified-behaviour notes in runs')
        for k, v in notes.most_common():
            print('  %3d  %s' % (v, k))
        files = collections.defaultdict(list)
        for r in results:
            files[r['test']].append(r['category'])
        print('\n## per file: all lines equal %d, some line different %d, of %d files' % (
            sum(all(c == 'run, equal to stored expectation' for c in cs) for cs in files.values()),
            sum(any(c == 'run, different' for c in cs) for cs in files.values()), len(files)))
    if not args.cpu:
        print('\n## disagreements (ir-interp vs slangi)')
        for r in results:
            if r['category'] == 'disagree':
                print('  ', r['test'], '| slangi rc', r['slangi_rc'], '| ir', r['interp_status'],
                      '| ir-vs-expect', r.get('interp_vs_expect'), '| slangi-vs-expect', r['slangi_vs_expect'])
        print('\n## interpreter stopped on undefined behaviour')
        for r in results:
            if r['category'].startswith('interp stopped'):
                print('  ', r['test'], '|', r['interp_status'])
        print('\n## slangi vs the test\'s own expectation (failures only)')
        for r in results:
            if r['slangi_vs_expect'].startswith('FAIL'):
                print('  ', r['test'], '|', r['slangi_vs_expect'][:160])
        print('\n## ir-interp vs expectation, for tests it runs')
        c = collections.Counter((r.get('interp_vs_expect') or '-')[:4] for r in results
                                if r['category'] in ('agree', 'disagree'))
        print('  ', dict(c))
        print('\n## outputs that change when LoadFromUninitializedMemory yields all-ones instead of 0')
        for r in results:
            if r.get('uninit_sensitive'):
                print('  ', r['test'])
        notes = collections.Counter(blocker_key(n) for r in results for n in r.get('notes', []))
        print('\n## unspecified-behaviour notes in runs')
        for k, v in notes.most_common():
            print('  %3d  %s' % (v, k))


if __name__ == '__main__':
    main()

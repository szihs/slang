#!/usr/bin/env python3
"""Differential checks for the capability system.

Mode `gen` (generator check, no compiler run). Two documented readings of `|`
are compared: the user guide's (disjunction) and the capdef header's (union of
alternatives that share target and stage keys).
  1. Parse source/slang/slang-capabilities.capdef.
  2. Feed it to cap-oracle, which expands every definition with the Lean
     transcription of the generator and with the documented meaning.
  3. Read the tables the real generator wrote
     (build/source/slang/capability/slang-generated-capability-defs-impl.h).
  4. Report (a) where the Lean transcription differs from the real table
     (a transcription error), and (b) where the documented meaning differs
     from the real table, as requirements (mutual entailment of the two
     alternative lists), and in which direction.

Mode `slangc` (compiler check): for each pair (X, Y) of capability names,
compile a compute entry point that calls a function marked [require(X)]
with `-capability Y` for target T, and record which of 41012 / 41013 / 36107 /
other errors appear. The prediction from the documented meaning is: no
diagnostic iff some alternative of X for target T is contained in the closure
of the target's own atoms plus Y.

Usage:
  cap_diff.py gen --capdef ... --impl ... --oracle ...
  cap_diff.py slangc --slangc ... --impl ... --target hlsl --profile sm_6_9 \
      --stage compute --pairs X:Y,X:Y ... --work DIR
"""
import argparse
import json
import os
import re
import subprocess
import sys


# ---------------------------------------------------------------- capdef

def parse_capdef(path):
    text = open(path).read()
    text = re.sub(r"//[^\n]*", "", text)
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    entries = []
    for stmt in text.split(";"):
        toks = re.findall(r"[A-Za-z_][A-Za-z_0-9]*|[:=|+]", stmt)
        if not toks:
            continue
        flavor, name = toks[0], toks[1]
        assert flavor in ("def", "alias", "abstract"), stmt
        rest = toks[2:]
        if rest and rest[0] in (":", "="):
            rest = rest[1:]
        assert all(t != "=" and t != ":" for t in rest), stmt
        alts, cur = [], []
        for t in rest:
            if t == "|":
                alts.append(cur)
                cur = []
            elif t == "+":
                continue
            else:
                cur.append(t)
        if cur:
            alts.append(cur)
        entries.append((flavor, name, alts))
    return entries


def oracle_input(entries):
    lines = []
    for flavor, name, alts in entries:
        lines.append(" ".join([flavor, name]) + "".join(" ; " + " ".join(a) for a in alts))
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------- tables

def load_tables(impl_path):
    text = open(impl_path).read()
    gens = {}
    for m in re.finditer(
        r"inline static CapabilityAtomSet (generatorOf_\w+)\(\)\n\{(.*?)\n\}", text, re.S
    ):
        bits = []
        for e in re.finditer(r"Element\((\d+)UL\), (\d+)\)", m.group(2)):
            word, idx = int(e.group(1)), int(e.group(2))
            bits += [idx * 64 + b for b in range(64) if word >> b & 1]
        gens[m.group(1)] = bits
    arr_body = re.search(r"static CapabilityAtomSet kCapabilityArray\[\] = \{(.*?)\n\};", text, re.S).group(1)
    arr = [gens[g] for g in re.findall(r"(generatorOf_\w+)\(\)", arr_body)]
    conj_body = re.search(r"static CapabilityAtomSet\* kCapabilityConjunctions\[\] = \{(.*?)\n\};", text, re.S).group(1)
    conj = [int(x) for x in re.findall(r"kCapabilityArray \+ (\d+)", conj_body)]
    info_body = re.search(r"kCapabilityNameInfos\[int\(CapabilityName::Count\)\] = \{(.*?)\n\};", text, re.S).group(1)
    infos = re.findall(
        r'fromLiteral\("(\w+)"\), CapabilityNameFlavor::(\w+), CapabilityName::(\w+), (\d+), \{ ?(?:kCapabilityConjunctions \+ (\d+), (\d+)|nullptr, 0) ?\}',
        info_body,
    )
    names = [i[0] for i in infos]
    out = {}
    for name, flavor, base, rank, off, cnt in infos:
        canon = []
        if off:
            for k in range(int(off), int(off) + int(cnt)):
                canon.append(frozenset(names[b] for b in arr[conj[k]]))
        out[name] = canon
    return out


# ---------------------------------------------------------------- compare

def parse_disj(s):
    s = s.strip()
    if not s:
        return []
    return [frozenset(c.split()) for c in s.split(";")]


def entails(r1, r2):
    """Every alternative of r1 contains an alternative of r2."""
    return all(any(b <= a for b in r2) for a in r1)


def gen_mode(args):
    entries = parse_capdef(args.capdef)
    res = subprocess.run([args.oracle], input=oracle_input(entries), capture_output=True, text=True, check=True)
    table = load_tables(args.impl)
    transcription_mismatch = []
    hdr_diff = []
    meaning = {"equal": 0, "real_stronger": [], "real_weaker": [], "incomparable": []}
    for line in res.stdout.splitlines():
        name, g, i, h = [p.strip() for p in line.split("|")]
        if name not in table:
            continue
        real = table[name]
        gen = parse_disj(g)
        intended = parse_disj(i)
        if set(gen) != set(real):
            transcription_mismatch.append((name, sorted(map(sorted, gen)), sorted(map(sorted, real))))
        if intended == [frozenset()]:  # abstract
            continue
        header = parse_disj(h)
        if not (entails(real, header) and entails(header, real)):
            hdr_diff.append((name, "real_stronger" if entails(real, header) else
                             "real_weaker" if entails(header, real) else "incomparable"))
        a = entails(real, intended)  # real at least as strong as intended
        b = entails(intended, real)
        if a and b:
            meaning["equal"] += 1
        elif a:
            meaning["real_stronger"].append(name)
        elif b:
            meaning["real_weaker"].append(name)
        else:
            meaning["incomparable"].append(name)
    report = {
        "definitions": len(entries),
        "transcription_mismatches": len(transcription_mismatch),
        "transcription_mismatch_examples": transcription_mismatch[: args.show],
        "meaning_equal": meaning["equal"],
        "real_stronger_than_documented": meaning["real_stronger"],
        "real_weaker_than_documented": meaning["real_weaker"],
        "incomparable": meaning["incomparable"],
        "differs_from_capdef_header_reading": hdr_diff,
    }
    if args.explain:
        out = {}
        intended_of = {}
        header_of = {}
        for line in res.stdout.splitlines():
            name, g, i, h = [p.strip() for p in line.split("|")]
            intended_of[name] = parse_disj(i)
            header_of[name] = parse_disj(h)
        for n in args.explain:
            out[n] = {
                "real": sorted(map(sorted, table[n])),
                "intended": sorted(map(sorted, intended_of[n])),
                "header": sorted(map(sorted, header_of[n])),
            }
        report["explain"] = out
    json.dump(report, sys.stdout, indent=1)
    print()


# ---------------------------------------------------------------- slangc

SRC = """[require({req})]
void needs() {{}}

[shader("compute")]
[numthreads(1,1,1)]
void computeMain()
{{
    needs();
}}
"""


def classify(stderr, code):
    codes = sorted(set(re.findall(r"\[E(\d+)\]", stderr)))
    if not codes and code == 0:
        return "ok"
    return ",".join(codes) + ("" if code == 0 else f" exit{code}")


def slangc_mode(args):
    os.makedirs(args.work, exist_ok=True)
    rows = []
    for pair in args.pairs.split(","):
        req, cap = pair.split(":")
        src = os.path.join(args.work, f"req_{req}.slang")
        with open(src, "w") as f:
            f.write(SRC.format(req=req))
        cmd = [args.slangc, src, "-target", args.target, "-profile", args.profile,
               "-entry", "computeMain", "-stage", "compute", "-o", os.path.join(args.work, "out.txt")]
        if cap != "-":
            cmd += ["-capability", cap]
        p = subprocess.run(cmd, capture_output=True, text=True)
        rows.append({"require": req, "capability": cap, "result": classify(p.stderr, p.returncode),
                     "cmd": " ".join(cmd), "stderr": p.stderr.strip().splitlines()[-3:] if p.stderr else []})
    json.dump(rows, sys.stdout, indent=1)
    print()


# ---------------------------------------------------------------- sweep

def sweep_mode(args):
    """For each capability X whose real expansion is stronger than the user-guide
    reading, and each user-guide alternative `a` of X for (target, compute) on the
    listed targets, compile [require(X)] code with `-capability <atoms of a>`.
    User-guide prediction: no capability diagnostic. Real-table prediction:
    41012 iff the real conjunction for (target, compute) is not contained in `a`
    (plus key atoms). Only the stated targets are run."""
    entries = parse_capdef(args.capdef)
    res = subprocess.run([args.oracle], input=oracle_input(entries), capture_output=True, text=True, check=True)
    table = load_tables(args.impl)
    abstr = {n for f, n, a in entries if f == "abstract"}
    keybase = {n: a[0][0] for f, n, a in entries if f == "def" and len(a) == 1 and a[0] and a[0][0] in abstr}
    keys = set(keybase)
    intended = {}
    for line in res.stdout.splitlines():
        name, g, i, h = [p.strip() for p in line.split("|")]
        intended[name] = parse_disj(i)
    os.makedirs(args.work, exist_ok=True)
    rows = []
    names = args.names.split(",") if args.names else [
        n for n in intended if n in table and intended[n] != [frozenset()]
        and not (entails(table[n], intended[n]) and entails(intended[n], table[n]))]
    for X in names:
        for tgt in args.targets.split(","):
            alts = [a for a in intended[X] if tgt in a and ("_compute" in a or not (a & {k for k, b in keybase.items() if b == "stage"}))]
            real = [c for c in table[X] if tgt in c and ("_compute" in c or not (c & {k for k, b in keybase.items() if b == "stage"}))]
            seen = set()
            for a in alts:
                feat = sorted(x for x in a - keys if x != "textualTarget")
                key = tuple(feat)
                if key in seen:
                    continue
                seen.add(key)
                predicted_real = "ok" if any((c - keys - {"textualTarget"}) <= set(feat) for c in real) else "41012"
                src = os.path.join(args.work, f"sweep_{X}.slang")
                with open(src, "w") as f:
                    f.write(SRC.format(req=X))
                cmd = [args.slangc, src, "-target", tgt, "-entry", "computeMain", "-stage", "compute",
                       "-o", os.path.join(args.work, "sweep.out")]
                if feat:
                    cmd += ["-capability", "+".join(feat)]
                p = subprocess.run(cmd, capture_output=True, text=True)
                rows.append({"require": X, "target": tgt, "capability": "+".join(feat),
                             "result": classify(p.stderr, p.returncode),
                             "user_guide_predicts": "ok", "real_table_predicts": predicted_real})
    summary = {}
    for r in rows:
        k = (r["result"], r["real_table_predicts"])
        summary[str(k)] = summary.get(str(k), 0) + 1
    json.dump({"runs": len(rows), "by_result_and_table_prediction": summary, "rows": rows}, sys.stdout, indent=1)
    print()


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="mode", required=True)
    g = sub.add_parser("gen")
    g.add_argument("--capdef", required=True)
    g.add_argument("--impl", required=True)
    g.add_argument("--oracle", required=True)
    g.add_argument("--show", type=int, default=5)
    g.add_argument("--explain", nargs="*")
    s = sub.add_parser("slangc")
    s.add_argument("--slangc", required=True)
    s.add_argument("--target", required=True)
    s.add_argument("--profile", required=True)
    s.add_argument("--pairs", required=True)
    s.add_argument("--work", required=True)
    w = sub.add_parser("sweep")
    w.add_argument("--capdef", required=True)
    w.add_argument("--impl", required=True)
    w.add_argument("--oracle", required=True)
    w.add_argument("--slangc", required=True)
    w.add_argument("--targets", default="hlsl,glsl,spirv")
    w.add_argument("--names", default="")
    w.add_argument("--work", required=True)
    args = ap.parse_args()
    if args.mode == "gen":
        gen_mode(args)
    elif args.mode == "sweep":
        sweep_mode(args)
    else:
        slangc_mode(args)


if __name__ == "__main__":
    main()

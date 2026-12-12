#!/usr/bin/env python3
"""Compare WGSL buffer layouts three ways.

For every test struct printed by `wgsl-oracle cases`, this script compiles a
small compute shader with `slangc -target wgsl` that puts the struct in a
buffer, and compares:

  (a) the offsets and sizes in slangc's reflection JSON (what the application
      is told);
  (b) the offsets the W3C WGSL rules give to the struct declarations in the
      emitted WGSL text (parsed here, laid out by `wgsl-oracle w3c`, which
      runs the Lean model `Slang.Layout.Wgsl`);
  (c) the Lean models of the compiler: the front-end rule reflection follows
      (`fe`), the IR rule the emitter follows (`ir`), and the W3C layout of the
      text the emission model predicts (`emit`).

It also records every rule of the W3C text that the emitted declarations
violate, under both readings of the uniform address space (`classic`: the
`uniform_buffer_standard_layout` feature is not supported; `standard`: it is),
and every compile failure.

No WGSL implementation is run: the evidence is the emitted text against the
W3C rules.

Usage:
    wgsl_diff.py --slangc PATH --oracle PATH [--count N] [--seed N]
                 [--major row|col] [--profile plain|wide]
                 [--configs default,dx] [--kinds cb,pb,sb,rwsb]
                 [--work DIR] [--jobs N] [--json OUT]
"""

import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import tempfile

# Buffer kinds: declaration, access prefix, which front-end rule reflection
# should follow, and which IR rule / emission model the emitter should follow
# under each configuration.
KINDS = {
    "cb": ("ConstantBuffer<S> gBuf;", "gBuf", "std140",
           {"default": "std140", "dx": "d3dcb"}),
    "pb": ("ParameterBlock<S> gBuf;", "gBuf", "std140",
           {"default": "std140", "dx": "d3dcb"}),
    "sb": ("StructuredBuffer<S> gBuf;", "gBuf[0]", "std430",
           {"default": "std430", "dx": None}),
    "rwsb": ("RWStructuredBuffer<S> gBuf;", "gBuf[0]", "std430",
             {"default": "std430", "dx": None}),
}

CONFIG_FLAGS = {"default": [], "dx": ["-fvk-use-dx-layout"]}

EMITTED_NAME = re.compile(r"^(S|T\d+)(?:_(std140|std430|default|natural))?_\d+$")


def shader_source(case, kind):
    decl, access, _, _ = KINDS[kind]
    return (case["decls"] + "\n" + decl + "\nRWStructuredBuffer<float> gOut;\n\n"
            + '[shader("compute")]\n[numthreads(1,1,1)]\n'
            + "void computeMain()\n{\n"
            + f"    gOut[0] = float({access}{case['leaf']});\n"
            + "}\n")


# ---------------------------------------------------------------- WGSL text

class TypeParser:
    """Recursive-descent parser for the WGSL type spellings slangc writes."""

    TOKEN = re.compile(r"\s*([A-Za-z_][A-Za-z0-9_]*|\d+[iu]?|[<>(),])")

    def __init__(self, text):
        self.toks = []
        pos = 0
        text = text.strip()
        while pos < len(text):
            m = self.TOKEN.match(text, pos)
            if not m:
                raise ValueError(f"cannot tokenize {text[pos:]!r}")
            self.toks.append(m.group(1))
            pos = m.end()
        self.i = 0

    def peek(self):
        return self.toks[self.i] if self.i < len(self.toks) else None

    def take(self, want=None):
        t = self.peek()
        if want is not None and t != want:
            raise ValueError(f"expected {want!r}, got {t!r}")
        self.i += 1
        return t

    def count(self):
        # `3`, `3i`, `3u` or `i32(3)` / `u32(3)`
        t = self.take()
        if t in ("i32", "u32"):
            self.take("(")
            n = self.count()
            self.take(")")
            return n
        return int(t.rstrip("iu"))

    def ty(self):
        t = self.take()
        m = re.fullmatch(r"vec(\d+)", t)
        if m:
            self.take("<")
            s = self.take()
            self.take(">")
            return ["vec", int(m.group(1)), s]
        m = re.fullmatch(r"mat(\d+)x(\d+)", t)
        if m:
            self.take("<")
            s = self.take()
            self.take(">")
            return ["mat", int(m.group(1)), int(m.group(2)), s]
        if t == "array":
            self.take("<")
            e = self.ty()
            if self.peek() == ",":
                self.take(",")
                n = self.count()
                self.take(">")
                return ["array", e, n]
            self.take(">")
            return ["rtarray", e]
        if t == "atomic":
            self.take("<")
            s = self.take()
            self.take(">")
            return ["atomic", s]
        if t in ("bool", "i32", "u32", "f32", "f16"):
            return [t]
        return ["struct", t]

    def parse(self):
        t = self.ty()
        if self.peek() is not None:
            raise ValueError(f"trailing tokens {self.toks[self.i:]}")
        return t


def parse_type(text):
    try:
        return TypeParser(text).parse()
    except (ValueError, IndexError):
        return ["other", text.strip()]


STRUCT_BLOCK = re.compile(r"^struct\s+(\w+)\s*\n\{\n(.*?)\n\};", re.M | re.S)
MEMBER = re.compile(r"^\s*((?:@\w+\([^)]*\)\s*)*)(\w+)\s*:\s*(.+?),?\s*$")
ATTR = re.compile(r"@(\w+)\(([^)]*)\)")
VAR = re.compile(r"var<(uniform|storage)[^>]*>\s+(\w+)\s*:\s*(.+?);")


def parse_wgsl(text):
    """Return ({struct: [(member name, type, align, size)]}, [(space, var, type)])."""
    structs = {}
    for m in STRUCT_BLOCK.finditer(text):
        members = []
        for line in m.group(2).splitlines():
            if not line.strip():
                continue
            mm = MEMBER.match(line)
            if not mm:
                members.append((line.strip(), ["other", line.strip()], None, None))
                continue
            attrs = dict(ATTR.findall(mm.group(1)))
            align = int(attrs["align"]) if "align" in attrs else None
            size = int(attrs["size"]) if "size" in attrs else None
            members.append((mm.group(2), parse_type(mm.group(3)), align, size))
        structs[m.group(1)] = members
    vars_ = [(m.group(1), m.group(2), parse_type(m.group(3))) for m in VAR.finditer(text)]
    return structs, vars_


def emitted_by_user_name(structs):
    """Map user struct names (S, T0, ...) to the emitted struct name."""
    out = {}
    for name in structs:
        m = EMITTED_NAME.match(name)
        if m:
            out.setdefault(m.group(1), []).append(name)
    return out


# ---------------------------------------------------------------- reflection

def parse_reflection(doc):
    """Return {struct name: (offsets, sizes)} for `gBuf`."""
    structs = {}

    def walk(t):
        kind = t.get("kind")
        if kind == "struct":
            offsets, sizes = [], []
            for f in t.get("fields", []):
                b = f.get("binding", {})
                offsets.append(b.get("offset"))
                sizes.append(b.get("size"))
                walk(f["type"])
            structs[t.get("name")] = (offsets, sizes)
        elif kind == "array":
            walk(t["elementType"])

    for p in doc.get("parameters", []):
        if p.get("name") != "gBuf":
            continue
        t = p["type"]
        if "elementVarLayout" in t:
            walk(t["elementVarLayout"]["type"])
        elif "resultType" in t:
            walk(t["resultType"])
    return structs


# ---------------------------------------------------------------- one compile

def compile_one(args, case, config, kind, work):
    stem = os.path.join(work, f"case{case['id']}_{args.major}_{config}_{kind}")
    with open(stem + ".slang", "w") as f:
        f.write(shader_source(case, kind))
    for ext in (".wgsl", ".json"):
        if os.path.exists(stem + ext):
            os.remove(stem + ext)
    cmd = [args.slangc, stem + ".slang", "-target", "wgsl", "-entry", "computeMain",
           "-stage", "compute", "-o", stem + ".wgsl", "-reflection-json", stem + ".json",
           "-matrix-layout-column-major" if args.major == "col" else "-matrix-layout-row-major",
           ] + CONFIG_FLAGS[config]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
        rc, out = proc.returncode, (proc.stdout + proc.stderr).strip()
    except subprocess.TimeoutExpired:
        rc, out = "timeout", ""
    rec = {"case": case["id"], "config": config, "kind": kind, "stem": stem,
           "rc": rc, "diag": out[:800]}
    if rc != 0 or not os.path.exists(stem + ".wgsl"):
        rec["failed"] = True
        return rec
    text = open(stem + ".wgsl").read()
    structs, vars_ = parse_wgsl(text)
    rec["structs"] = structs
    rec["vars"] = vars_
    rec["reflection"] = parse_reflection(json.load(open(stem + ".json")))
    return rec


def w3c_request(rec):
    return json.dumps({
        "structs": {n: [[t, a, s] for (_, t, a, s) in ms] for n, ms in rec["structs"].items()},
        "vars": [{"space": sp, "type": t} for (sp, name, t) in rec["vars"]
                 if name.startswith("gBuf")],
    })


def error_class(diag):
    m = re.search(r"(internal error\[E\d+\]|error\[E\d+\])[^\n]*", diag)
    return m.group(0)[:160] if m else (diag.splitlines()[0][:160] if diag else "no output")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--slangc", required=True)
    ap.add_argument("--oracle", required=True)
    ap.add_argument("--count", type=int, default=50)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--major", choices=["row", "col"], default="col")
    ap.add_argument("--profile", choices=["plain", "wide"], default="plain")
    ap.add_argument("--configs", default="default,dx")
    ap.add_argument("--kinds", default="cb,pb,sb,rwsb")
    ap.add_argument("--work", default=None)
    ap.add_argument("--jobs", type=int, default=5)
    ap.add_argument("--json", default=None, help="write every problem as JSON lines here")
    args = ap.parse_args()

    work = args.work or tempfile.mkdtemp(prefix="wgsl-diff-")
    os.makedirs(work, exist_ok=True)

    out = subprocess.run(
        [args.oracle, "cases", str(args.count), str(args.seed), args.major, args.profile],
        capture_output=True, text=True, check=True).stdout
    cases = [json.loads(line) for line in out.splitlines() if line.strip()]
    cases = [c for c in cases if c["leaf"] is not None]
    by_id = {c["id"]: c for c in cases}

    jobs = [(c, cfg, k) for c in cases for cfg in args.configs.split(",")
            for k in args.kinds.split(",")]
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        recs = list(pool.map(lambda j: compile_one(args, j[0], j[1], j[2], work), jobs))

    ok = [r for r in recs if not r.get("failed")]
    w3c = subprocess.run([args.oracle, "w3c"], input="\n".join(w3c_request(r) for r in ok) + "\n",
                         capture_output=True, text=True, check=True).stdout.splitlines()
    assert len(w3c) == len(ok), (len(w3c), len(ok))
    for r, line in zip(ok, w3c):
        r["w3c"] = json.loads(line)

    problems = []  # (category, rec, detail)

    def add(cat, r, detail):
        problems.append((cat, r, detail))

    for r in recs:
        if r.get("failed"):
            add("compile-failure", r, error_class(r["diag"]))
            continue
        case = by_id[r["case"]]
        _, _, fe_rule, ir_by_cfg = KINDS[r["kind"]]
        ir_rule = ir_by_cfg[r["config"]]
        refl = r["reflection"]
        emitted = emitted_by_user_name(r["structs"])
        lay = r["w3c"]["structs"]
        for user, fe in case["fe"][fe_rule].items():
            names = emitted.get(user, [])
            if len(names) != 1:
                add("emitted-struct-not-found", r, f"{user}: {names}")
                continue
            w = lay.get(names[0])
            got = refl.get(user)
            if got is None:
                add("reflection-missing", r, user)
                continue
            # (c) front-end model against reflection
            if got[0] != fe["offsets"] or got[1] != fe["fieldSizes"]:
                add("fe-model-vs-reflection", r,
                    f"{user}: reflection {got[0]} sizes {got[1]}, FE {fe['offsets']} sizes {fe['fieldSizes']}")
            if w is None:
                add("w3c-no-layout", r, f"{user} ({names[0]}): the W3C table gives no layout "
                    f"(member types: {[t for (_, t, _, _) in r['structs'][names[0]]]})")
                continue
            # (a) against (b): the finding class
            if got[0] != w["offsets"]:
                add("reflection-vs-w3c-offsets", r,
                    f"{user} ({names[0]}): reflection {got[0]}, W3C {w['offsets']}")
            elif got[1] != w["fieldSizes"]:
                add("reflection-vs-w3c-sizes", r,
                    f"{user} ({names[0]}): reflection sizes {got[1]}, W3C {w['fieldSizes']}")
            # (c) IR model and emission model against (b)
            if ir_rule is not None:
                irm = case["ir"][ir_rule][user]
                if irm["offsets"] != w["offsets"]:
                    add("ir-model-vs-w3c-offsets", r,
                        f"{user}: IR {ir_rule} {irm['offsets']}, W3C {w['offsets']}")
                em = case["emit"][ir_rule].get(user)
                if em is None:
                    add("emit-model-no-layout", r, user)
                elif em["offsets"] != w["offsets"] or em["size"] != w["size"] or em["align"] != w["align"]:
                    add("emit-model-vs-w3c", r,
                        f"{user}: model {em['offsets']} {em['size']}/{em['align']}, "
                        f"W3C {w['offsets']} {w['size']}/{w['align']}")
        for reading in ("classic", "standard"):
            seen = set()
            for v in r["w3c"][reading]:
                key = (v["section"], re.sub(r"\d+", "N", re.sub(r"^\w+: ", "", v["what"])))
                if key in seen:
                    continue
                seen.add(key)
                add(f"w3c-violation-{reading}", r, f"[{v['section']}] {v['what']}")

    tally = {}
    for r in recs:
        key = (r["config"], r["kind"])
        t = tally.setdefault(key, {"runs": 0, "failed": 0, "clean": 0})
        t["runs"] += 1
        if r.get("failed"):
            t["failed"] += 1
    dirty = {(r["case"], r["config"], r["kind"]) for (cat, r, _) in problems
             if cat not in ("w3c-violation-standard",)}
    for r in recs:
        if (r["case"], r["config"], r["kind"]) not in dirty:
            tally[(r["config"], r["kind"])]["clean"] += 1

    print(f"{len(cases)} structs, {len(recs)} compilations ({args.major}-major, "
          f"profile {args.profile}), work dir {work}")
    for key in sorted(tally):
        t = tally[key]
        print(f"  {key[0]:8} {key[1]:5}: {t['clean']}/{t['runs']} clean, {t['failed']} failed to compile")

    by_cat = {}
    for cat, r, detail in problems:
        by_cat.setdefault(cat, []).append((r, detail))
    for cat in sorted(by_cat):
        items = by_cat[cat]
        cases_hit = len({(r["case"], r["config"], r["kind"]) for r, _ in items})
        print(f"\n{cat}: {len(items)} items in {cases_hit} compilations")
        groups = {}
        for r, detail in items:
            g = detail if cat in ("compile-failure",) or cat.startswith("w3c-violation") else cat
            if cat.startswith("w3c-violation"):
                g = re.sub(r"\d+", "N", re.sub(r"^\[[^\]]*\] \w+: ", "", detail))
            groups.setdefault((r["config"], r["kind"], g), []).append((r, detail))
        for (cfg, kind, g), its in sorted(groups.items(), key=lambda kv: -len(kv[1]))[:10]:
            r, detail = its[0]
            print(f"  {cfg}/{kind} x{len(its)}: case {r['case']}: {detail}")
    if args.json:
        with open(args.json, "w") as f:
            for cat, r, detail in problems:
                f.write(json.dumps({"category": cat, "case": r["case"], "config": r["config"],
                                    "kind": r["kind"], "stem": r["stem"], "detail": detail}) + "\n")
    return 1 if any(not c.startswith("w3c-violation-standard") for c in by_cat) else 0


if __name__ == "__main__":
    sys.exit(main())

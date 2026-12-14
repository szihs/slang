#!/usr/bin/env python3
"""Compare the layouts slangc reports with the layouts the Lean models expect.

For every test struct printed by `layout-oracle`, this script compiles a small
shader that puts the struct in a constant buffer or a structured buffer, and
reads back two things:

* the member offsets in the emitted SPIR-V, which come from the IR layout
  rules (`slang-ir-layout.cpp`); compared with the model `Slang.Layout.IR`
* the offsets in the reflection JSON, which come from the front-end layout
  rules (`slang-type-layout.cpp`); compared with `Slang.Layout.FrontEnd`

Usage:
    layout_diff.py --slangc PATH --oracle PATH [--count N] [--seed N]
                   [--profile plain|wide] [--work DIR] [--jobs N]
"""

import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import tempfile

# Each configuration: slangc flags, and for each buffer kind the rule that the
# IR model and the front-end model are expected to follow.
CONFIGS = {
    "default": {
        "flags": [],
        "cb": {"ir": "std140", "fe": "std140"},
        "sb": {"ir": "std430", "fe": "std430"},
    },
    "scalar": {
        "flags": ["-fvk-use-scalar-layout"],
        "cb": {"ir": "natural", "fe": "default"},
        "sb": {"ir": "natural", "fe": "default"},
    },
    "dx": {
        "flags": ["-fvk-use-dx-layout"],
        "cb": {"ir": "d3dcb", "fe": "hlslcb"},
        "sb": {"ir": "natural", "fe": "default"},
    },
    "c": {
        "flags": ["-fvk-use-c-layout"],
        "cb": {"ir": "c", "fe": "cpu"},
        "sb": {"ir": "c", "fe": "cpu"},
    },
}

# The D3D check: compile to DXIL and read the offsets DXC itself assigned to
# the constant buffer, which is the layout a D3D application has to match.
DXC_FE_RULE = "hlslcb"

BUFFER_DECL = {
    "cb": ("ConstantBuffer<S> gBuf;", "gBuf"),
    "sb": ("RWStructuredBuffer<S> gBuf;", "gBuf[0]"),
}

STRUCT_NAME = re.compile(r"^(S|T\d+)(?:_(.+))?$")


def shader_source(case, kind):
    decl, access = BUFFER_DECL[kind]
    return (
        case["decls"]
        + "\n"
        + decl
        + "\nRWStructuredBuffer<float> gOut;\n\n"
        + '[shader("compute")]\n[numthreads(1,1,1)]\n'
        + "void computeMain()\n{\n"
        + f"    gOut[0] = float({access}{case['leaf']});\n"
        + "}\n"
    )


def parse_spirv(text):
    """Return ({struct name: {member index: offset}}, {array strides})."""
    names = {}
    for m in re.finditer(r'^OpName (%\S+) "([^"]*)"', text, re.M):
        names[m.group(1)] = m.group(2)
    structs = {}
    for m in re.finditer(r"^OpMemberDecorate (%\S+) (\d+) Offset (\d+)", text, re.M):
        name = names.get(m.group(1), m.group(1))
        sm = STRUCT_NAME.match(name)
        if not sm:
            continue
        structs.setdefault(sm.group(1), {})[int(m.group(2))] = int(m.group(3))
    strides = set()
    for m in re.finditer(r"^OpDecorate (%_arr_\S+) ArrayStride (\d+)", text, re.M):
        strides.add(int(m.group(2)))
    return structs, strides


def parse_reflection(doc):
    """Return ({struct name: (offsets, sizes)}, {array strides}) for `gBuf`."""
    structs = {}
    strides = set()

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
            strides.add(t.get("uniformStride"))
            walk(t["elementType"])

    for p in doc.get("parameters", []):
        if p.get("name") != "gBuf":
            continue
        t = p["type"]
        if "elementVarLayout" in t:
            walk(t["elementVarLayout"]["type"])
        elif "resultType" in t:
            walk(t["resultType"])
    return structs, strides


def parse_dxil_offsets(text):
    """Offsets DXC lists for the fields of `gBuf`, in listing order."""
    offsets = []
    inside = False
    for line in text.splitlines():
        if "cbuffer gBuf" in line:
            inside = True
            continue
        if not inside:
            continue
        if re.match(r"^;\s*\} gBuf", line):
            break
        m = re.search(r"; Offset:\s*(\d+)", line)
        if m:
            offsets.append(int(m.group(1)))
    return offsets


def run_dxc(args, case, work):
    stem = os.path.join(work, f"case{case['id']}_dxc_cb")
    with open(stem + ".slang", "w") as f:
        f.write(shader_source(case, "cb"))
    cmd = [
        args.slangc, stem + ".slang",
        "-target", "dxil-asm", "-entry", "computeMain", "-profile", "cs_6_2",
        "-o", stem + ".dxil.txt", "-reflection-json", stem + ".json",
        "-matrix-layout-column-major" if args.major == "col" else "-matrix-layout-row-major",
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True)
    result = {"case": case["id"], "config": "dxc", "kind": "cb", "problems": []}
    if proc.returncode != 0 or not os.path.exists(stem + ".dxil.txt"):
        result["problems"].append(("compile", (proc.stdout + proc.stderr).strip()[:600]))
        return result
    want = case["fe"][DXC_FE_RULE]
    got = parse_dxil_offsets(open(stem + ".dxil.txt").read())
    if got != want["flat"]:
        result["problems"].append(
            ("dxc-offsets", f"DXC {got}, FE model {want['flat']}"))
    got_structs, got_strides = parse_reflection(json.load(open(stem + ".json")))
    for name, exp in want["structs"].items():
        got_s = got_structs.get(name)
        if got_s is None:
            result["problems"].append(("reflect-missing", name))
        elif got_s[0] != exp["offsets"]:
            result["problems"].append(
                ("reflect-offsets", f"{name}: slangc {got_s[0]}, FE model {exp['offsets']}"))
    return result


def run_one(args, case, config_name, kind, work):
    if config_name == "dxc":
        return run_dxc(args, case, work)
    config = CONFIGS[config_name]
    stem = os.path.join(work, f"case{case['id']}_{config_name}_{kind}")
    with open(stem + ".slang", "w") as f:
        f.write(shader_source(case, kind))
    cmd = [
        args.slangc, stem + ".slang",
        "-target", "spirv-asm", "-entry", "computeMain", "-stage", "compute",
        "-o", stem + ".spvasm", "-reflection-json", stem + ".json",
        "-matrix-layout-column-major" if args.major == "col" else "-matrix-layout-row-major",
    ] + config["flags"]
    env = dict(os.environ, SLANG_RUN_SPIRV_VALIDATION="1")
    proc = subprocess.run(cmd, capture_output=True, text=True, env=env)
    result = {"case": case["id"], "config": config_name, "kind": kind, "problems": []}
    if proc.returncode != 0 or not os.path.exists(stem + ".spvasm"):
        result["problems"].append(("compile", (proc.stdout + proc.stderr).strip()[:600]))
        return result
    if proc.stderr.strip():
        result["problems"].append(("diagnostic", proc.stderr.strip()[:600]))

    rules = config[kind]

    # SPIR-V offsets against the IR model.
    want = case["ir"][rules["ir"]]
    got_structs, got_strides = parse_spirv(open(stem + ".spvasm").read())
    for name, exp in want["structs"].items():
        got = got_structs.get(name)
        if got is None:
            result["problems"].append(("spirv-missing", name))
            continue
        got_list = [got.get(i) for i in range(len(exp["offsets"]))]
        if got_list != exp["offsets"]:
            result["problems"].append(
                ("spirv-offsets", f"{name}: slangc {got_list}, IR model {exp['offsets']}"))
    if got_strides != set(want["strides"]):
        result["problems"].append(
            ("spirv-strides", f"slangc {sorted(got_strides)}, IR model {sorted(set(want['strides']))}"))

    # Reflection offsets against the front-end model.
    want = case["fe"][rules["fe"]]
    got_structs, got_strides = parse_reflection(json.load(open(stem + ".json")))
    for name, exp in want["structs"].items():
        got = got_structs.get(name)
        if got is None:
            result["problems"].append(("reflect-missing", name))
            continue
        if got[0] != exp["offsets"]:
            result["problems"].append(
                ("reflect-offsets", f"{name}: slangc {got[0]}, FE model {exp['offsets']}"))
        if got[1] != exp["fieldSizes"]:
            result["problems"].append(
                ("reflect-sizes", f"{name}: slangc {got[1]}, FE model {exp['fieldSizes']}"))
    if got_strides != set(want["strides"]):
        result["problems"].append(
            ("reflect-strides", f"slangc {sorted(got_strides)}, FE model {sorted(set(want['strides']))}"))
    return result


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--slangc", required=True)
    ap.add_argument("--oracle", required=True)
    ap.add_argument("--count", type=int, default=50)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--major", choices=["row", "col"], default="row")
    ap.add_argument("--profile", choices=["plain", "wide"], default="plain")
    ap.add_argument("--configs", default=",".join(CONFIGS))
    ap.add_argument("--work", default=None)
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--summary",
                    help="write the result of this run as JSON for gen_check.py: the number of comparisons, "
                         "and each observation that the model does not predict with its category")
    args = ap.parse_args()

    work = args.work or tempfile.mkdtemp(prefix="layout-diff-")
    os.makedirs(work, exist_ok=True)

    out = subprocess.run(
        [args.oracle, "cases", str(args.count), str(args.seed), args.major, args.profile],
        capture_output=True, text=True, check=True).stdout
    cases = [json.loads(line) for line in out.splitlines() if line.strip()]
    cases = [c for c in cases if c["leaf"] is not None]

    jobs = [(c, cfg, kind) for c in cases for cfg in args.configs.split(",")
            for kind in (("cb",) if cfg == "dxc" else ("cb", "sb"))]
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
        results = list(pool.map(lambda j: run_one(args, j[0], j[1], j[2], work), jobs))

    tally = {}
    for r in results:
        key = (r["config"], r["kind"])
        t = tally.setdefault(key, {"runs": 0, "clean": 0})
        t["runs"] += 1
        if not r["problems"]:
            t["clean"] += 1
    print(f"{len(cases)} structs, {len(results)} compilations, work dir {work}")
    for key in sorted(tally):
        t = tally[key]
        print(f"  {key[0]:8} {key[1]}: {t['clean']}/{t['runs']} agree")

    by_kind = {}
    for r in results:
        for kind, detail in r["problems"]:
            by_kind.setdefault(kind, []).append((r, detail))
    for kind in sorted(by_kind):
        items = by_kind[kind]
        print(f"\n{kind}: {len(items)}")
        for r, detail in items[: args.jobs if kind == "compile" else 12]:
            print(f"  case {r['case']} {r['config']}/{r['kind']}: {detail}")
    if args.summary:
        items, details = {}, {}
        for r in results:
            for n, (kind, detail) in enumerate(r["problems"]):
                key = f"case{r['case']} {r['config']}/{r['kind']} {kind} {n}"
                items[key] = f"{r['config']}/{r['kind']} {kind}"
                details[key] = detail.splitlines()[0][:300] if detail else ""
        clean = sum(1 for r in results if not r["problems"])
        with open(args.summary, "w") as f:
            json.dump({"total": len(results), "classes": {"agree": clean, "differs": len(results) - clean},
                       "items": items, "details": details}, f, indent=1, sort_keys=True)
    return 1 if by_kind else 0


if __name__ == "__main__":
    sys.exit(main())

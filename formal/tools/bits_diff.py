#!/usr/bin/env python3
"""Run the core-module integer bit operations on the CPU target and on slangi, and
compare with the Lean reference (`bits-oracle`).

For every (operation, type) pair printed by `bits-oracle cases`, this script writes
one Slang program that evaluates the operation three ways:

* C: with a literal argument, which Slang may fold at compile time;
* R: with an argument loaded from a global table inside a loop, so Slang cannot fold it;
* V: (unary operations) on a 2-vector built from two table entries, which checks that
  the vector overload is the scalar body applied per component.

It compiles the program with `slangc -target exe` (host C++ compiler, so the CPU
prelude's `SLANG_GCC_FAMILY` branch is the one exercised), runs it, and compares each
printed value with `ref` and with the CPU model's prediction `cpu`.

It also runs one small program per (operation, type) through `slangi`.

Usage:
    bits_diff.py --slangc PATH --slangi PATH --oracle PATH --count N --seed S
                 --work DIR [--jobs J] [--libdir DIR] [--include DIR]
"""

import argparse
import collections
import concurrent.futures
import json
import os
import subprocess
import sys

UNARY = ["countbits", "firstbithigh", "firstbitlow", "reversebits"]


def result_expr(op, ty, w, expr):
    """Slang expression that prints the result of `expr` as an unsigned w-bit pattern."""
    if op in ("reversebits", "bitfieldExtract", "bitfieldInsert"):
        mask = (1 << w) - 1
        return f"(uint64_t({expr}) & {mask}ull)"
    return f"uint64_t({expr})"


def call(op, ty, args):
    if op in UNARY:
        return f"{op}({args[0]})"
    if op == "bitfieldExtract":
        return f"bitfieldExtract({args[0]}, {args[1]}, {args[2]})"
    return f"bitfieldInsert({args[0]}, {args[1]}, {args[2]}, {args[3]})"


def program(op, ty, w, cases):
    n = len(cases)
    xs = ", ".join(f"{c['x']}ull" for c in cases)
    lines = [f"static const uint64_t X[{n}] = {{ {xs} }};"]
    if op == "bitfieldInsert":
        ins = ", ".join(f"{c['ins']}ull" for c in cases)
        lines.append(f"static const uint64_t I[{n}] = {{ {ins} }};")
    if op.startswith("bitfield"):
        offs = ", ".join(f"{c['off']}u" for c in cases)
        bits = ", ".join(f"{c['bits']}u" for c in cases)
        lines.append(f"static const uint OFF[{n}] = {{ {offs} }};")
        lines.append(f"static const uint BITS[{n}] = {{ {bits} }};")
    lines.append("export __extern_cpp int main()\n{")
    # Constant arguments.
    for i, c in enumerate(cases):
        if op in UNARY:
            args = [f"{ty}({c['x']}ull)"]
        elif op == "bitfieldExtract":
            args = [f"{ty}({c['x']}ull)", f"{c['off']}u", f"{c['bits']}u"]
        else:
            args = [f"{ty}({c['x']}ull)", f"{ty}({c['ins']}ull)", f"{c['off']}u", f"{c['bits']}u"]
        e = result_expr(op, ty, w, call(op, ty, args))
        lines.append(f'    printf("C {i} %llu\\n", {e});')
    # Run-time arguments.
    lines.append(f"    for (int i = 0; i < {n}; i++)\n    {{")
    if op in UNARY:
        args = [f"{ty}(X[i])"]
    elif op == "bitfieldExtract":
        args = [f"{ty}(X[i])", "OFF[i]", "BITS[i]"]
    else:
        args = [f"{ty}(X[i])", f"{ty}(I[i])", "OFF[i]", "BITS[i]"]
    e = result_expr(op, ty, w, call(op, ty, args))
    lines.append(f'        printf("R %d %llu\\n", i, {e});')
    if op in UNARY:
        lines.append(f"        vector<{ty},2> v = vector<{ty},2>({ty}(X[i]), {ty}(X[(i + 1) % {n}]));")
        lines.append(f"        let r = {op}(v);")
        lines.append(
            f'        printf("V %d %llu %llu\\n", i, {result_expr(op, ty, w, "r.x")}, {result_expr(op, ty, w, "r.y")});'
        )
    lines.append("    }\n    return 0;\n}\n")
    return "\n".join(lines)


def run_group(key, cases, args):
    op, ty = key
    w = cases[0]["w"]
    base = os.path.join(args.work, f"{op}_{ty}")
    src = base + ".slang"
    exe = base + ".exe"
    with open(src, "w") as f:
        f.write(program(op, ty, w, cases))
    cmd = [args.slangc, src, "-o", exe, "-target", "exe", "-Xgenericcpp", f"-I{args.include}"]
    p = subprocess.run(cmd, capture_output=True, text=True)
    if p.returncode != 0:
        errs = [l for l in p.stderr.splitlines() if "error" in l][:2]
        return key, {"compiled": False, "cmd": " ".join(cmd), "errors": errs}, cases
    env = dict(os.environ, DYLD_LIBRARY_PATH=args.libdir, LD_LIBRARY_PATH=args.libdir)
    r = subprocess.run([exe], capture_output=True, text=True, env=env)
    got = collections.defaultdict(dict)
    for line in r.stdout.splitlines():
        parts = line.split()
        if parts and parts[0] in ("C", "R"):
            got[parts[0]][int(parts[1])] = parts[2]
        elif parts and parts[0] == "V":
            got["V"][int(parts[1])] = (parts[2], parts[3])
    return key, {"compiled": True, "cmd": " ".join(cmd), "got": got, "rc": r.returncode}, cases


def slangi_probe(op, ty, args):
    path = os.path.join(args.work, f"slangi_{op}_{ty}.slang")
    if op in UNARY:
        body = f"{ty} x = {ty}(5ull);\n    printf(\"%llu\\n\", uint64_t({op}(x)));"
    elif op == "bitfieldExtract":
        body = f"{ty} x = {ty}(0xF0ull);\n    printf(\"%llu\\n\", uint64_t(bitfieldExtract(x, 4u, 3u)));"
    else:
        body = f"{ty} x = {ty}(0xF0ull);\n    printf(\"%llu\\n\", uint64_t(bitfieldInsert(x, {ty}(1ull), 0u, 2u)));"
    with open(path, "w") as f:
        f.write("void main()\n{\n    " + body + "\n}\n")
    p = subprocess.run([args.slangi, path], capture_output=True, text=True)
    first = (p.stdout.strip().splitlines() or p.stderr.strip().splitlines() or [""])[0]
    return (op, ty), p.returncode, first


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--slangc", required=True)
    ap.add_argument("--slangi", required=True)
    ap.add_argument("--oracle", required=True)
    ap.add_argument("--count", type=int, default=16)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--work", required=True)
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--libdir", default="")
    ap.add_argument("--include", default="")
    ap.add_argument("--summary",
                    help="write the result of this run as JSON for gen_check.py: the number of comparisons, "
                         "and each observation that the model does not predict with its category")
    args = ap.parse_args()
    os.makedirs(args.work, exist_ok=True)

    out = subprocess.run([args.oracle, "cases", str(args.count), str(args.seed)],
                         capture_output=True, text=True, check=True).stdout
    groups = collections.OrderedDict()
    for line in out.splitlines():
        c = json.loads(line)
        groups.setdefault((c["op"], c["ty"]), []).append(c)

    stats = collections.Counter()
    findings = collections.defaultdict(list)
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as ex:
        futs = [ex.submit(run_group, k, v, args) for k, v in groups.items()]
        for fut in concurrent.futures.as_completed(futs):
            key, res, cases = fut.result()
            model_rejects = all(c["cpu"] == "rejected" for c in cases)
            if not res["compiled"]:
                kind = "rejected_predicted" if model_rejects else "rejected_UNPREDICTED"
                stats[kind] += 1
                findings[kind].append((key, res["errors"]))
                continue
            if model_rejects:
                stats["compiled_but_model_rejects"] += 1
                findings["compiled_but_model_rejects"].append((key, ""))
            for i, c in enumerate(cases):
                checks = [("C", res["got"]["C"].get(i)), ("R", res["got"]["R"].get(i))]
                if "V" in res["got"]:
                    v = res["got"]["V"].get(i)
                    checks.append(("V.x", v[0] if v else None))
                for mode, val in checks:
                    stats["values"] += 1
                    if val == c["ref"]:
                        stats["agree_ref"] += 1
                        if c["cpu"] not in (c["ref"], "ub", "unmodelled"):
                            stats["agree_ref_but_model_differs"] += 1
                            findings["agree_ref_but_model_differs"].append((key, mode, c, val))
                        continue
                    if val == c["cpu"]:
                        kind = "differs_from_ref_as_model_predicts"
                    elif c["cpu"] == "ub":
                        kind = "differs_from_ref_model_says_ub"
                    elif c["cpu"] == "unmodelled":
                        kind = "differs_from_ref_unmodelled"
                    else:
                        kind = "differs_from_ref_UNEXPLAINED"
                    stats[kind] += 1
                    findings[kind].append((key, mode, c, val))

    probes = []
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as ex:
        futs = [ex.submit(slangi_probe, op, ty, args) for (op, ty) in groups.keys()]
        for fut in concurrent.futures.as_completed(futs):
            probes.append(fut.result())

    print("== CPU target (slangc -target exe)")
    print(f"programs: {len(groups)}")
    for k in sorted(stats):
        print(f"{k}: {stats[k]}")
    for kind in sorted(findings):
        if kind == "agree_ref":
            continue
        print(f"\n-- {kind}")
        byk = collections.defaultdict(list)
        for item in findings[kind]:
            byk[item[0]].append(item[1:])
        for key, items in byk.items():
            print(f"  {key[0]} {key[1]}: {len(items)}")
            for it in items[:3]:
                if len(it) == 3:
                    mode, c, val = it
                    extra = "" if "off" not in c else f" off={c['off']} bits={c['bits']}"
                    extra += "" if "ins" not in c else f" ins={c['ins']}"
                    print(f"     [{mode}] x={c['x']}{extra} ref={c['ref']} cpu-model={c['cpu']} got={val}")
                else:
                    print(f"     {it}")
    print("\n== slangi")
    ok = sum(1 for _, rc, _ in probes if rc == 0)
    print(f"programs: {len(probes)}, ran: {ok}, failed: {len(probes) - ok}")
    for key, rc, first in sorted(probes):
        print(f"  {key[0]} {key[1]}: rc={rc} {first[:100]}")
    bad = stats["differs_from_ref_UNEXPLAINED"] + stats["rejected_UNPREDICTED"] + stats["compiled_but_model_rejects"]
    if args.summary:
        # A value whose model result is "ub" or "unmodelled" can change between runs, so it is never an item.
        items, details = {}, {}
        for kind in ("differs_from_ref_UNEXPLAINED", "agree_ref_but_model_differs"):
            for (op, ty), mode, c, val in findings[kind]:
                name = " ".join(f"{x}={c[x]}" for x in ("x", "off", "bits", "ins") if x in c)
                key = f"cpu {op} {ty} {mode} {name}"
                items[key] = f"cpu {op} {ty} " + ("not as the model" if kind.endswith("UNEXPLAINED") else "as the reference, not as the model")
                details[key] = f"reference {c['ref']}, model {c['cpu']}, slangc {val}"
        for kind, text in (("rejected_UNPREDICTED", "does not compile"), ("compiled_but_model_rejects", "compiles, the model rejects it")):
            for (op, ty), errors in findings[kind]:
                items[f"cpu {op} {ty} compile"] = f"cpu {op} {ty} {text}"
                details[f"cpu {op} {ty} compile"] = str(errors[0])[:300] if errors else ""
        for (op, ty), rc, first in probes:
            if rc != 0:
                items[f"slangi {op} {ty}"] = "slangi does not run the operation"
                details[f"slangi {op} {ty}"] = first[:300]
        total = stats["values"] + len(groups) + len(probes)
        with open(args.summary, "w") as f:
            json.dump({"total": total, "classes": dict(stats), "items": items, "details": details},
                      f, indent=1, sort_keys=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

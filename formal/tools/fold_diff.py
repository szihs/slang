#!/usr/bin/env python3
"""Compare integer constant folding and run-time evaluation in Slang with the Lean models.

`fold-oracle cases N SEED` prints test cases (binary and unary operators, casts) with the
values the Lean models expect. For each case this script builds Slang programs that evaluate
the same expression three ways and runs them with `slangi`:

* front: the expression is a generic value argument, `K_T<(expr)>.get()`, so the front end's
  folder (`BuiltinOperationIntVal::tryFoldImpl`) must produce the constant. Expected: the
  `front` field. Cases the front end does not fold are compiled one per file, and must fail
  to compile (E30002 / E30005 / "expected a compile-time constant").
* sccp: the expression with literal operands in a function body, so IR SCCP folds it.
  Expected: `sccp`, or, where SCCP leaves it unfolded (target-defined), the VM's value.
  Division or remainder by a literal zero must fail with E30002; those are compiled one
  per file.
* run: the operands are read from an array at an index the optimizer cannot know, so the VM
  computes the expression. Expected: `vm`. Cases where the VM's C++ has undefined behaviour
  (division by zero) are not run.

Every printed value is `uint64_t(result)` in decimal, which is the stored word of the
models (sign-extended for signed types).

Usage:
    fold_diff.py --slangi PATH --oracle PATH [--random N] [--seed S] [--work DIR]
                 [--batch N] [--jobs J] [--fail-sample N]
"""

import argparse
import collections
import concurrent.futures
import json
import os
import random
import subprocess
import sys

OPS = {
    "add": "+", "sub": "-", "mul": "*", "div": "/", "rem": "%", "shl": "<<", "shr": ">>",
    "band": "&", "bor": "|", "bxor": "^", "eq": "==", "ne": "!=", "lt": "<", "le": "<=",
    "gt": ">", "ge": ">=", "land": "&&", "lor": "||",
}
UNOPS = {"neg": "-", "bnot": "~", "lnot": "!"}
COMPARE = {"eq", "ne", "lt", "le", "gt", "ge", "land", "lor"}
TYPES = ["bool", "int8_t", "int16_t", "int", "int64_t", "uint8_t", "uint16_t", "uint", "uint64_t"]


def lit(ty, word):
    """A Slang literal of type `ty` whose stored word is `word`."""
    if ty == "bool":
        return "true" if int(word) else "false"
    return f"{ty}({int(word):#x}ULL)"


def result_type(case):
    if case["k"] == "bin":
        return "bool" if case["op"] in COMPARE else case["t"]
    if case["k"] == "un":
        return "bool" if case["op"] == "lnot" else case["t"]
    return case["d"]


def expr(case, a, b=None):
    if case["k"] == "bin":
        return f"({a} {OPS[case['op']]} {b})"
    if case["k"] == "un":
        return f"({UNOPS[case['op']]}{a})"
    return f"{case['d']}({a})"


def lit_expr(case):
    if case["k"] == "bin":
        return expr(case, lit(case["t"], case["x"]), lit(case["ct"], case["y"]))
    return expr(case, lit(case["t"], case["x"]))


PRELUDE = "".join(
    f"struct K_{t}<let V : {t}> {{ static uint64_t get() {{ return uint64_t(V); }} }}\n"
    for t in TYPES
)


def front_program(cases):
    lines = [PRELUDE, "void main()\n{"]
    for c in cases:
        lines.append(f'    printf("%llu\\n", K_{result_type(c)}<{lit_expr(c)}>.get());')
    lines.append("}\n")
    return "\n".join(lines)


def sccp_program(cases):
    lines = ["void main()\n{"]
    for i, c in enumerate(cases):
        lines.append(f"    {result_type(c)} r{i} = {lit_expr(c)};")
        lines.append(f'    printf("%llu\\n", uint64_t(r{i}));')
    lines.append("}\n")
    return "\n".join(lines)


def run_program(cases):
    # Operand words in one array; `k` is 0 at run time but not a constant to SCCP.
    data = []
    body = []
    for i, c in enumerate(cases):
        ia = len(data)
        data.append(int(c["x"]))
        if c["k"] == "bin":
            ib = len(data)
            data.append(int(c["y"]))
            a = f"{c['t']}(D[{ia} + k])" if c["t"] != "bool" else f"(D[{ia} + k] != 0)"
            b = f"{c['ct']}(D[{ib} + k])" if c["ct"] != "bool" else f"(D[{ib} + k] != 0)"
            e = expr(c, a, b)
        else:
            a = f"{c['t']}(D[{ia} + k])" if c["t"] != "bool" else f"(D[{ia} + k] != 0)"
            e = expr(c, a)
        body.append(f"    {result_type(c)} r{i} = {e};")
        body.append(f'    printf("%llu\\n", uint64_t(r{i}));')
    arr = ", ".join(f"{v:#x}ULL" for v in data)
    return "\n".join(
        [
            "void main()\n{",
            f"    uint64_t D[{len(data)}] = {{ {arr} }};",
            "    int k = 0;",
            "    for (int i = 0; i < 2; i++) k += i;",
            "    k -= 1;",
        ]
        + body
        + ["}\n"]
    )


def run_slangi(slangi, path):
    p = subprocess.run([slangi, path], capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout, p.stderr


def check_batch(slangi, work, name, program_fn, cases, expected):
    """Run one batch and compare the printed values with `expected`. If the whole file fails
    (a compile error or a VM execution error), split the batch in halves and retry, so one bad
    case does not hide the others; a failing single case is reported with its stderr.
    Returns (number of cases compared, list of problems)."""
    path = os.path.join(work, name + ".slang")
    with open(path, "w") as f:
        f.write(program_fn(cases))
    rc, out, err = run_slangi(slangi, path)
    if rc != 0:
        if len(cases) == 1:
            return 0, [{"file": path, "case": cases[0], "expr": lit_expr(cases[0]),
                        "error": err.strip()[:600]}]
        h = len(cases) // 2
        n1, p1 = check_batch(slangi, work, name + "a", program_fn, cases[:h], expected[:h])
        n2, p2 = check_batch(slangi, work, name + "b", program_fn, cases[h:], expected[h:])
        return n1 + n2, p1 + p2
    got = out.split()
    bad = []
    if len(got) != len(cases):
        return 0, [{"file": path, "error": f"printed {len(got)} values for {len(cases)} cases"}]
    for c, g, e in zip(cases, got, expected):
        if g != e:
            bad.append({"file": path, "case": c, "got": g, "expected": e, "expr": lit_expr(c)})
    return len(cases), bad


def check_fail(slangi, work, name, program, case, mode):
    path = os.path.join(work, name + ".slang")
    with open(path, "w") as f:
        f.write(program)
    rc, out, err = run_slangi(slangi, path)
    diag = [d for d in ("E30002", "E30005", "E40012", "E39999") if d in err]
    if rc == 0:
        return [{"file": path, "case": case, "mode": mode, "error": "compiled, expected failure",
                 "stdout": out.strip()}]
    if not diag:
        return [{"file": path, "case": case, "mode": mode, "error": "unexpected diagnostic",
                 "stderr": err.strip()[:1000]}]
    return []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--slangi", required=True)
    ap.add_argument("--oracle", required=True)
    ap.add_argument("--random", type=int, default=20)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--work", required=True)
    ap.add_argument("--batch", type=int, default=400)
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--fail-sample", type=int, default=200)
    ap.add_argument("--summary",
                    help="write the result of this run as JSON for gen_check.py: the number of comparisons, "
                         "and each observation that the model does not predict with its category")
    args = ap.parse_args()

    os.makedirs(args.work, exist_ok=True)
    out = subprocess.run(
        [args.oracle, "cases", str(args.random), str(args.seed)],
        capture_output=True, text=True, check=True,
    ).stdout
    cases = [json.loads(l) for l in out.splitlines() if l.strip()]

    jobs = []  # (name, kind, program, cases, expected)
    fails = []  # (name, program, case, mode)

    def batches(lst):
        for i in range(0, len(lst), args.batch):
            yield i // args.batch, lst[i : i + args.batch]

    # front end
    # `!x` on a non-bool integer: the front end rejects it as a generic value argument
    # (E39999 "expression does not evaluate to a compile-time constant"), because the
    # implicit int-to-bool conversion is not folded there. Those cases are checked as
    # expected failures, not as folded values.
    def front_rejects(c):
        return c["k"] == "un" and c["op"] == "lnot" and c["t"] != "bool"
    fe_ok = [c for c in cases if c["front"] is not None and not front_rejects(c)]
    fe_no = [c for c in cases if c["front"] is None or front_rejects(c)]
    for i, b in batches(fe_ok):
        jobs.append((f"front-{i}", front_program, b, [c["front"] for c in b]))
    # sccp: folded, or left to the VM (target-defined); not division by a zero literal
    sc_ok = [c for c in cases if c["sccp"] is not None or c.get("vm") is not None]
    sc_no = [c for c in cases if c["sccp"] is None and c.get("vm") is None and c["k"] == "bin"]
    for i, b in batches(sc_ok):
        exp = [c["sccp"] if c["sccp"] is not None else c["vm"] for c in b]
        jobs.append((f"sccp-{i}", sccp_program, b, exp))
    # run time
    rt = [c for c in cases if c.get("vm") is not None or c["k"] == "cast"]
    for i, b in batches(rt):
        exp = [c["vm"] if c["k"] != "cast" else c["ref"] for c in b]
        jobs.append((f"run-{i}", run_program, b, exp))

    rng = random.Random(args.seed)
    for j, c in enumerate(rng.sample(fe_no, min(args.fail_sample, len(fe_no)))):
        fails.append((f"front-fail-{j}", front_program([c]), c, "front"))
    for j, c in enumerate(rng.sample(sc_no, min(args.fail_sample, len(sc_no)))):
        fails.append((f"sccp-fail-{j}", sccp_program([c]), c, "sccp"))

    problems = []
    compared = collections.Counter()
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as ex:
        futs = {ex.submit(check_batch, args.slangi, args.work, n, p, cs, e): n.split("-")[0]
                for n, p, cs, e in jobs}
        ffuts = [ex.submit(check_fail, args.slangi, args.work, n, p, c, m)
                 for n, p, c, m in fails]
        for f in concurrent.futures.as_completed(list(futs) + ffuts):
            r = f.result()
            if f in futs:
                compared[futs[f]] += r[0]
                problems.extend(r[1])
            else:
                problems.extend(r)

    n_front, n_sccp, n_run = len(fe_ok), len(sc_ok), len(rt)
    print(f"cases from oracle: {len(cases)}")
    print(f"front-end folded expressions checked: {n_front}")
    print(f"SCCP-mode expressions checked: {n_sccp} "
          f"(folded {sum(1 for c in sc_ok if c['sccp'] is not None)}, "
          f"left to VM {sum(1 for c in sc_ok if c['sccp'] is None)})")
    print(f"run-time expressions checked: {n_run}")
    print(f"expected-failure compilations: {len(fails)} "
          f"(front {min(args.fail_sample, len(fe_no))} of {len(fe_no)}, "
          f"sccp {min(args.fail_sample, len(sc_no))} of {len(sc_no)})")
    print(f"values compared (after splitting failed files): front {compared['front']}, "
          f"sccp {compared['sccp']}, run {compared['run']}")
    print(f"mismatches / errors: {len(problems)}")
    cat = collections.Counter()
    for p in problems:
        c = p.get("case", {})
        mode = os.path.basename(p["file"]).split("-")[0]
        kind = "mismatch" if "got" in p else "error"
        cat[(mode, kind, c.get("k"), c.get("op", ""), c.get("t"), c.get("d", ""))] += 1
    for k, v in sorted(cat.items(), key=lambda kv: [str(x) for x in kv[0]]):
        print(f"  {v:6d}  {' '.join(str(x) for x in k)}")
    for p in problems[:200]:
        print(json.dumps(p))
    if args.summary:
        ident = ("k", "op", "t", "ct", "d", "x", "y")
        items, details = {}, {}
        for p in problems:
            c = p.get("case", {})
            mode = os.path.basename(p["file"]).split("-")[0]
            kind = "mismatch" if "got" in p else "error"
            name = " ".join(f"{x}={c[x]}" for x in ident if x in c) if c else os.path.basename(p["file"])
            key = f"{mode} {kind} {name}"
            items[key] = " ".join(str(x) for x in (mode, kind, c.get("k"), c.get("op"), c.get("t"), c.get("d")) if x)
            if "got" in p:
                details[key] = f"model {p['expected']}, slangi {p['got']}"
            else:
                details[key] = (str(p.get("error", "")).splitlines() or [""])[0][:300]
        total = compared["front"] + compared["sccp"] + compared["run"] + len(fails)
        with open(args.summary, "w") as f:
            json.dump({"total": total, "classes": {"agree": total - len(problems), "differs": len(problems)},
                       "items": items, "details": details}, f, indent=1, sort_keys=True)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Generated-program check: run the differential harnesses with a fixed seed and compare with a baseline.

A harness (`formal/tools/*_diff.py`) makes many small Slang programs, gets the expected result of
each from a Lean model, and gets the real result from the compiler. With `--summary FILE` a
harness writes what it found:

    {"total": N, "classes": {...}, "items": {key: category}, "details": {key: text}}

`total` is the number of comparisons. `items` holds each observation that the Lean model does
not predict. The key names the generated case, and the category names the kind of difference.
`classes` and `details` are for the report only.

This tool runs each harness of `formal/ci/generated.json` and compares `total` and `items` with
the recorded result in `formal/ci/generated/<platform>.json`:

    gen_check.py list
    gen_check.py check  --build build/Release --repo . --platform linux-release [--report r.md]
    gen_check.py record --build build/Release --repo . --platform linux-release [--note TEXT]
    gen_check.py check  ... --seed 7      # other programs: only the categories are compared

It needs Python 3, a build of the compiler, and the Lean oracle programs (`--oracles`, by
default `formal/.lake/build/bin`). `formal/ci/README.md` gives the result classes.
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
FORMAL = os.path.dirname(HERE)
DEFAULT_MANIFEST = os.path.join(FORMAL, "ci", "generated.json")
DEFAULT_ORACLES = os.path.join(FORMAL, ".lake", "build", "bin")
CLASSES = ("changed", "failed", "new-category", "unstable", "new", "explored", "same")
FAIL_ON = ("changed", "failed", "new-category")


def load_manifest(path):
    with open(path, encoding="utf-8") as f:
        runs = json.load(f)["runs"]
    seen = set()
    for r in runs:
        for key in ("id", "tool", "oracle", "args"):
            if key not in r:
                raise SystemExit("manifest: run %r has no %r" % (r.get("id"), key))
        if r["id"] in seen:
            raise SystemExit("manifest: duplicate run id %s" % r["id"])
        seen.add(r["id"])
        r.setdefault("seed", None)
        r.setdefault("timeout", 1800)
    return runs


def select(runs, only):
    if not only:
        return runs
    want = set(only.split(","))
    picked = [r for r in runs if r["id"] in want or r["id"].split(".")[0] in want]
    if not picked:
        raise SystemExit("no run matches --only %s" % only)
    return picked


def baseline_path(args):
    return args.baseline or os.path.join(FORMAL, "ci", "generated", args.platform + ".json")


def observe(run, args, root, seed):
    """Run one harness. Return its summary, or a dict with the key `failed` and the reason."""
    work = tempfile.mkdtemp(prefix=run["id"].replace(".", "-") + "-", dir=root)
    summary = os.path.join(work, "summary.json")
    build = os.path.abspath(args.build)
    values = {
        "slangc": os.path.join(build, "bin", "slangc"),
        "slangi": os.path.join(build, "bin", "slangi"),
        "lib": os.path.join(build, "lib"),
        "include": os.path.join(os.path.abspath(args.repo), "include"),
        "oracle": os.path.join(os.path.abspath(args.oracles), run["oracle"]),
        "work": os.path.join(work, "w"),
        "jobs": str(args.jobs),
        "seed": str(seed),
    }
    if not os.path.exists(values["oracle"]):
        return {"failed": "the oracle program %s is not built" % run["oracle"]}
    argv = [sys.executable, "-I", os.path.join(HERE, run["tool"])]
    # The words are split before the values are put in, so a path with a space stays one word.
    argv += [a.format(**values) for a in run["args"].split()] + ["--summary", summary]
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=run["timeout"])
    except subprocess.TimeoutExpired:
        return {"failed": "no result after %d s" % run["timeout"]}
    # A harness exits with status 1 when it has differences, so only the summary file counts.
    if not os.path.exists(summary):
        tail = (p.stderr.strip().splitlines() or p.stdout.strip().splitlines() or ["no output"])[-1]
        return {"failed": "the harness wrote no summary (exit %d): %s" % (p.returncode, tail[:200])}
    with open(summary, encoding="utf-8") as f:
        return json.load(f)


def differences(base, obs, unstable):
    """Return (list of sentences, new keys, gone keys) for an observation against its baseline entry."""
    old = {k: v for k, v in base["items"].items() if k not in unstable}
    now = {k: v for k, v in obs["items"].items() if k not in unstable}
    new = sorted(k for k in now if k not in old)
    gone = sorted(k for k in old if k not in now)
    moved = sorted(k for k in now if k in old and now[k] != old[k])
    text = []
    if base["total"] != obs["total"]:
        text.append("comparisons %d -> %d" % (base["total"], obs["total"]))
    if new:
        text.append("%d new difference(s)" % len(new))
    if gone:
        text.append("%d known difference(s) gone" % len(gone))
    if moved:
        text.append("%d difference(s) with another category" % len(moved))
    return text, new + moved, gone


def check_one(run, base, args, root):
    """Return (class, sentences, observation, new keys, gone keys) for one run."""
    seed = args.seed if args.seed is not None and run["seed"] is not None else run["seed"]
    obs = observe(run, args, root, seed)
    if "failed" in obs:
        return "failed", [obs["failed"]], obs, [], []
    if base is None:
        return "new", ["no baseline entry"], obs, sorted(obs["items"]), []
    if seed != run["seed"]:
        # Other programs than the recorded ones: a key means nothing, so compare the categories.
        known = set(base["items"].values())
        fresh = sorted(k for k, v in obs["items"].items() if v not in known)
        if fresh:
            cats = sorted({obs["items"][k] for k in fresh})
            return "new-category", ["category not in the baseline: " + "; ".join(cats[:6])], obs, fresh, []
        return "explored", ["seed %s: %d differences, all of a known category" % (seed, len(obs["items"]))], obs, [], []
    unstable = set(base.get("unstable", []))
    text, new, gone = differences(base, obs, unstable)
    if not text:
        return "same", [], obs, [], []
    # A second run prevents a false result from a busy machine or a value that is not stable.
    obs2 = observe(run, args, root, seed)
    if "failed" in obs2:
        return "failed", [obs2["failed"]], obs2, [], []
    text2, new2, gone2 = differences(base, obs2, unstable)
    if (obs2["total"], obs2["items"]) != (obs["total"], obs["items"]):
        return "unstable", ["two runs gave different results: " + "; ".join(text)], obs, new, gone
    return "changed", text2, obs2, new2, gone2


def cmd_list(args):
    for r in load_manifest(args.manifest):
        print("%-22s %-16s seed %-5s %s" % (r["id"], r["tool"], r["seed"], r.get("note", "")))


def cmd_check(args):
    runs = select(load_manifest(args.manifest), args.only)
    path = baseline_path(args)
    base_all = {}
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            base_all = json.load(f).get("runs", {})
    root = tempfile.mkdtemp(prefix="gen-check-")
    t0 = time.time()
    rows = []
    try:
        for r in runs:
            t1 = time.time()
            cls, text, obs, new, gone = check_one(r, base_all.get(r["id"]), args, root)
            rows.append({
                "id": r["id"], "class": cls, "note": "; ".join(text),
                "total": obs.get("total"), "known": len(obs.get("items", {})),
                "classes": obs.get("classes", {}), "seconds": round(time.time() - t1, 1),
                "new": [{"key": k, "category": obs["items"].get(k, ""), "detail": obs.get("details", {}).get(k, "")} for k in new],
                "gone": [{"key": k, "category": (base_all.get(r["id"]) or {}).get("items", {}).get(k, "")} for k in gone],
            })
            print("%-22s %-13s %s" % (r["id"], cls, "; ".join(text)))
    finally:
        if not args.keep:
            shutil.rmtree(root, ignore_errors=True)
    elapsed = time.time() - t0
    counts = {c: sum(1 for row in rows if row["class"] == c) for c in CLASSES}
    line = ", ".join("%s %d" % (c, counts[c]) for c in CLASSES if counts[c] or c in ("same", "changed"))
    print("%s; %d runs, %d comparisons in %.0f s" % (line, len(rows), sum(row["total"] or 0 for row in rows), elapsed))
    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump({"platform": args.platform, "seconds": round(elapsed, 1), "counts": counts, "runs": rows}, f, indent=1)
    if args.report:
        write_report(args, rows, elapsed)
    return 1 if any(row["class"] in FAIL_ON for row in rows) else 0


def write_report(args, rows, elapsed):
    out = ["# Generated-program check (%s)" % args.platform, ""]
    bad = [row for row in rows if row["class"] in FAIL_ON]
    if bad:
        out.append("%d run(s) changed. A changed run is a fixed finding, a new difference between the compiler "
                   "and a Lean model, or a possible regression." % len(bad))
    else:
        out.append("No run changed.")
    out += ["", "| Run | Class | Comparisons | Differences that the model does not predict | What differs |",
            "| --- | --- | --- | --- | --- |"]
    for row in rows:
        out.append("| `%s` | %s | %s | %s | %s |" % (
            row["id"], row["class"], row["total"] if row["total"] is not None else "",
            row["known"], row["note"].replace("|", "\\|")))
    out += ["", "Total %d comparisons in %.0f seconds." % (sum(row["total"] or 0 for row in rows), elapsed), ""]
    for row in rows:
        for title, key in (("New differences", "new"), ("Known differences that are gone", "gone")):
            if row["class"] in ("same", "explored") or not row[key]:
                continue
            out += ["<details><summary>%s in %s (%d)</summary>" % (title, row["id"], len(row[key])), "", "```text"]
            for item in row[key][:40]:
                out.append("%s  [%s]  %s" % (item["key"], item["category"], item.get("detail", "")))
            if len(row[key]) > 40:
                out.append("... and %d more" % (len(row[key]) - 40))
            out += ["```", "", "</details>", ""]
    with open(args.report, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")


def cmd_record(args):
    runs = select(load_manifest(args.manifest), args.only)
    path = baseline_path(args)
    old, old_note = {}, ""
    if args.only and os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        old, old_note = data.get("runs", {}), data.get("note", "")
    root = tempfile.mkdtemp(prefix="gen-check-")
    entries = dict(old)
    try:
        for r in runs:
            a = observe(r, args, root, r["seed"])
            b = observe(r, args, root, r["seed"])
            for o in (a, b):
                if "failed" in o:
                    raise SystemExit("%s: %s" % (r["id"], o["failed"]))
            # A key that is in one of the two runs only is not stable, and `check` ignores it.
            unstable = sorted(k for k in set(a["items"]) ^ set(b["items"])) + \
                sorted(k for k in set(a["items"]) & set(b["items"]) if a["items"][k] != b["items"][k])
            if a["total"] != b["total"]:
                raise SystemExit("%s: two runs made %d and %d comparisons" % (r["id"], a["total"], b["total"]))
            e = {"total": a["total"], "classes": a["classes"],
                 "items": {k: v for k, v in sorted(a["items"].items()) if k not in unstable}}
            if unstable:
                e["unstable"] = unstable
            entries[r["id"]] = e
            print("%-22s recorded: %d comparisons, %d differences that the model does not predict%s" % (
                r["id"], e["total"], len(e["items"]), ", %d not stable" % len(unstable) if unstable else ""))
    finally:
        if not args.keep:
            shutil.rmtree(root, ignore_errors=True)
    ids = [r["id"] for r in load_manifest(args.manifest)]
    entries = {k: entries[k] for k in ids if k in entries}
    out = {"platform": args.platform, "note": args.note if args.note is not None else old_note, "runs": entries}
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(out, f, indent=1, sort_keys=False)
        f.write("\n")
    print("wrote", path)
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("list", "check", "record"):
        p = sub.add_parser(name)
        p.add_argument("--manifest", default=DEFAULT_MANIFEST)
        if name == "list":
            continue
        p.add_argument("--build", required=True, help="build folder with bin/ and lib/")
        p.add_argument("--repo", required=True, help="slang checkout (for include/)")
        p.add_argument("--oracles", default=DEFAULT_ORACLES, help="folder with the Lean oracle programs")
        p.add_argument("--platform", required=True)
        p.add_argument("--baseline", help="baseline file (default formal/ci/generated/<platform>.json)")
        p.add_argument("--only", help="comma separated run ids (layout.row-plain) or areas (layout)")
        p.add_argument("--jobs", type=int, default=4)
        p.add_argument("--keep", action="store_true", help="keep the temporary work folder")
        if name == "check":
            p.add_argument("--seed", type=int, help="use this seed in place of the recorded one; only categories are compared")
            p.add_argument("--report", help="write a Markdown report")
            p.add_argument("--json", help="write a JSON report")
        else:
            p.add_argument("--note", help="text stored in the baseline, for example the commit")
    args = ap.parse_args()
    return {"list": cmd_list, "check": cmd_check, "record": cmd_record}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())

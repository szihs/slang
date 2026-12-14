#!/usr/bin/env python3
"""Run the saved reproductions of the formal findings and compare them with a baseline.

Each check of formal/ci/manifest.json runs one command on one reproduction under
formal/repro/. The observation of a check is the exit status, the presence of a few
literal marker strings in the normalized output, and a SHA-256 of that output.
The baseline formal/ci/baseline/<platform>.json holds the observation of each check
on one platform. `check` runs the checks again and reports what changed.

Subcommands:
  record  run every check twice and write the baseline of a platform
  check   run every check, compare with the baseline, exit 1 when a check changed
  probe   run checks once and print the normalized output (to write markers)
  list    print the checks

Standard library only. See formal/ci/README.md.
"""

import argparse
import concurrent.futures
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

FORMAL = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_MANIFEST = os.path.join(FORMAL, "ci", "manifest.json")
BASELINE_DIR = os.path.join(FORMAL, "ci", "baseline")
REPRO_DIR = os.path.join(FORMAL, "repro")
KINDS = ("slangi", "slangc", "preprocess", "exe", "script")
# Result classes of `check`, in the order of the report.
CLASSES = ("changed", "unstable", "text-changed", "new", "missing", "same")
DEFAULT_TIMEOUT = 30
MAX_OUTPUT = 4 * 1024 * 1024
TEXT_SUFFIXES = (
    ".hlsl", ".glsl", ".wgsl", ".metal", ".cu", ".cpp", ".h", ".ll", ".spvasm",
    ".json", ".txt", ".ptx", ".slang", ".c",
)


# ---------------------------------------------------------------- manifest

def load_manifest(path):
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
    checks = data["checks"] if isinstance(data, dict) else data
    defaults = data.get("defaults", {}) if isinstance(data, dict) else {}
    seen = set()
    for c in checks:
        for key in ("id", "finding", "file", "kind"):
            if key not in c:
                raise SystemExit("manifest: check %r has no %r" % (c.get("id"), key))
        if c["kind"] not in KINDS:
            raise SystemExit("manifest: check %s has unknown kind %r" % (c["id"], c["kind"]))
        if c["id"] in seen:
            raise SystemExit("manifest: duplicate check id %s" % c["id"])
        seen.add(c["id"])
        c.setdefault("args", [])
        c.setdefault("env", {})
        c.setdefault("timeout", defaults.get("timeout", DEFAULT_TIMEOUT))
        c.setdefault("markers", [])
        c.setdefault("absent", [])
        c.setdefault("fixed_markers", [])
        c.setdefault("text", True)
    return checks


def select(checks, only):
    if not only:
        return checks
    wanted = [w.strip() for w in only.split(",") if w.strip()]
    out = []
    for c in checks:
        for w in wanted:
            if c["id"] == w or w == "F%d" % c["finding"] or c["id"].startswith(w + "."):
                out.append(c)
                break
    if not out:
        raise SystemExit("--only %s selects no check" % only)
    return out


# ---------------------------------------------------------------- running

class Runner:
    def __init__(self, build, repo, workroot):
        self.build = os.path.abspath(build)
        self.repo = os.path.abspath(repo)
        self.workroot = workroot
        self.slangc = os.path.join(self.build, "bin", "slangc")
        self.slangi = os.path.join(self.build, "bin", "slangi")
        for tool in (self.slangc, self.slangi):
            if not os.path.exists(tool):
                raise SystemExit("not found: %s" % tool)
        lib = os.path.join(self.build, "lib")
        self.base_env = dict(os.environ)
        for var in ("DYLD_LIBRARY_PATH", "LD_LIBRARY_PATH"):
            old = self.base_env.get(var)
            self.base_env[var] = lib + (os.pathsep + old if old else "")
        self.base_env["SLANG_BUILD"] = self.build
        self.base_env["SLANG_ROOT"] = self.repo
        self.base_env.pop("SLANG_RUN_SPIRV_VALIDATION", None)
        self.counter = 0
        self.lock = threading.Lock()

    def _workdir(self, check):
        with self.lock:
            self.counter += 1
            n = self.counter
        d = os.path.join(self.workroot, "%04d-%s" % (n, re.sub(r"[^A-Za-z0-9._-]", "_", check["id"])))
        os.makedirs(d)
        return d

    def _expand(self, s, file_name):
        return (s.replace("{file}", file_name).replace("{out}", "out")
                .replace("{repo}", self.repo).replace("{build}", self.build))

    def _exec(self, argv, cwd, env, timeout):
        """Run argv; return (exit, output). Kill the process group on timeout."""
        try:
            p = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                 start_new_session=True)
        except OSError as e:
            return "spawn-error", str(e)
        try:
            out, _ = p.communicate(timeout=timeout)
            rc = p.returncode
        except subprocess.TimeoutExpired:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except OSError:
                pass
            out, _ = p.communicate()
            rc = "timeout"
        finally:
            # Children that outlive the main process are killed too.
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except OSError:
                pass
        if isinstance(rc, int) and rc < 0:
            try:
                rc = "signal:" + signal.Signals(-rc).name
            except ValueError:
                rc = "signal:%d" % -rc
        text = out[:MAX_OUTPUT].decode("utf-8", errors="replace")
        return rc, text

    def run(self, check):
        """Run one check once; return (exit, raw output, workdir)."""
        work = self._workdir(check)
        src = os.path.join(REPRO_DIR, check["file"])
        env = dict(self.base_env)
        for k, v in check["env"].items():
            env[k] = self._expand(str(v), "")
        timeout = check["timeout"]
        kind = check["kind"]
        if os.path.isdir(src):
            dst = os.path.join(work, os.path.basename(src.rstrip("/")))
            shutil.copytree(src, dst)
            cwd = dst
            file_name = "."
        else:
            shutil.copy(src, work)
            cwd = work
            file_name = os.path.basename(src)
        args = [self._expand(a, file_name) for a in check["args"]]
        parts = []
        rc = "no-command"
        if kind == "slangi":
            rc, out = self._exec([self.slangi] + args, cwd, env, timeout)
            parts.append(out)
        elif kind == "slangc":
            rc, out = self._exec([self.slangc] + args, cwd, env, timeout)
            parts.append(out)
        elif kind == "preprocess":
            rc, out = self._exec([self.slangc, "-E", file_name] + args, cwd, env, timeout)
            parts.append(out)
        elif kind == "exe":
            main_file = check.get("main", file_name)
            compile_argv = [self.slangc, main_file, "-target", "exe", "-o", "out",
                            "-Xgenericcpp", "-I" + os.path.join(self.repo, "include")] + args
            crc, cout = self._exec(compile_argv, cwd, env, timeout)
            parts.append(cout)
            exe = os.path.join(cwd, "out")
            if crc != 0 or not os.path.exists(exe):
                rc = "compile:%s" % crc
            else:
                parts.append("=== run ===\n")
                rrc, rout = self._exec([exe] + [self._expand(a, file_name) for a in check.get("run_args", [])],
                                       cwd, env, check.get("run_timeout", timeout))
                parts.append(rout)
                rc = rrc
        elif kind == "script":
            script = check.get("script", "run.sh")
            rc, out = self._exec(["sh", script] + args, cwd, env, timeout)
            parts.append(out)
        if kind in ("slangc", "preprocess"):
            parts.extend(self._read_outputs(cwd))
        return rc, "".join(parts), work

    @staticmethod
    def _read_outputs(cwd):
        """Append the text files the compiler wrote with -o {out}.<ext>."""
        parts = []
        for name in sorted(os.listdir(cwd)):
            if not name.startswith("out"):
                continue
            path = os.path.join(cwd, name)
            if not os.path.isfile(path):
                continue
            with open(path, "rb") as f:
                data = f.read(MAX_OUTPUT)
            if name.endswith(TEXT_SUFFIXES):
                parts.append("\n=== file %s ===\n" % name)
                parts.append(data.decode("utf-8", errors="replace"))
            else:
                parts.append("\n=== file %s (binary) ===\n" % name)
        return parts


# ---------------------------------------------------------------- observation

# Addresses (0x1234abcd5678) but not 32-bit or 64-bit constants such as 0x7fc00000.
HEX_RE = re.compile(r"\b0x[0-9a-fA-F]{9,12}\b")
SYSTMP_RE = re.compile(r"(?:/private)?(?:/tmp|/var/folders)/[A-Za-z0-9._/-]*")


def normalize(text, runner, work):
    reps = []
    for path, tag in ((work, "{work}"), (runner.workroot, "{tmp}"), (runner.build, "{build}"),
                      (runner.repo, "{repo}")):
        for p in {path, os.path.realpath(path)}:
            reps.append((p, tag))
    reps.sort(key=lambda r: -len(r[0]))
    for p, tag in reps:
        text = text.replace(p, tag)
    # Temporary files of the downstream C++ compiler have random names.
    text = SYSTMP_RE.sub("{systmp}", text)
    text = HEX_RE.sub("0x?", text)
    lines = [l.rstrip() for l in text.replace("\r\n", "\n").split("\n")]
    while lines and not lines[-1]:
        lines.pop()
    return "\n".join(lines) + "\n"


def source_missing(check):
    """Return True when the reproduction of a check is not in formal/repro.

    A branch gets a reproduction file only after its issue is filed, so the manifest can name
    files that a checkout does not have yet."""
    src = os.path.join(REPRO_DIR, check["file"])
    if not os.path.exists(src):
        return True
    return os.path.isdir(src) and "main" in check and not os.path.exists(os.path.join(src, check["main"]))


def observe(check, runner):
    """Run a check once; return (observation, normalized text), or (None, "") when its file is missing."""
    if source_missing(check):
        return None, ""
    t0 = time.time()
    rc, raw, work = runner.run(check)
    text = normalize(raw, runner, work)
    obs = {
        "exit": rc,
        "markers": {m: (m in text) for m in check["markers"]},
        "absent": {m: (m not in text) for m in check["absent"]},
        "fixed": {m: (m in text) for m in check["fixed_markers"]},
        # A check with `"text": false` prints a value that changes between runs, so its text has no hash.
        "sha256": hashlib.sha256(text.encode("utf-8")).hexdigest() if check["text"] else None,
        "seconds": round(time.time() - t0, 2),
    }
    return obs, text


def key_of(obs):
    return (obs["exit"], tuple(sorted(obs["markers"].items())), tuple(sorted(obs["absent"].items())))


# ---------------------------------------------------------------- comparison

def compare(check, base, obs):
    """Return (class, list of differences) for an observation against its baseline entry."""
    if base is None:
        return "new", ["no baseline entry"]
    diffs = []
    if base["exit"] != obs["exit"]:
        diffs.append("exit %s -> %s" % (base["exit"], obs["exit"]))
    for group, word_true, word_false in (("markers", "present", "gone"), ("absent", "absent", "now present")):
        for m, now in obs[group].items():
            if m not in base.get(group, {}):
                diffs.append("`%s` not in baseline" % short(m))
            elif base[group][m] != now:
                diffs.append("`%s` %s" % (short(m), word_true if now else word_false))
    if diffs:
        return "changed", diffs
    if base.get("sha256") and obs["sha256"] and base["sha256"] != obs["sha256"]:
        return "text-changed", ["output text differs"]
    return "same", []


def short(s, n=40):
    s = s.replace("\n", "\\n").replace("|", "\\|").replace("`", "'")
    return s if len(s) <= n else s[: n - 3] + "..."


def looks_fixed(check, obs):
    return bool(check["fixed_markers"]) and all(obs["fixed"].values())


# ---------------------------------------------------------------- commands

def make_runner(args):
    keep = getattr(args, "keep", False)
    root = tempfile.mkdtemp(prefix="repro-check-")
    runner = Runner(args.build, args.repo, root)
    return runner, root, keep


def cleanup(root, keep):
    if keep:
        print("work files kept in %s" % root, file=sys.stderr)
    else:
        shutil.rmtree(root, ignore_errors=True)


def parallel(fn, items, jobs):
    results = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, jobs)) as ex:
        futs = {ex.submit(fn, it): it["id"] for it in items}
        done = 0
        for fut in concurrent.futures.as_completed(futs):
            results[futs[fut]] = fut.result()
            done += 1
            if sys.stderr.isatty():
                print("\r%d/%d" % (done, len(items)), end="", file=sys.stderr)
    if sys.stderr.isatty():
        print(file=sys.stderr)
    return results


def baseline_path(args):
    return os.path.abspath(args.baseline or os.path.join(BASELINE_DIR, args.platform + ".json"))


def cmd_list(args):
    checks = select(load_manifest(args.manifest), args.only)
    for c in checks:
        print("%-45s %-10s %s" % (c["id"], c["kind"], c["file"]))
    findings = sorted({c["finding"] for c in checks})
    print("%d checks, %d findings" % (len(checks), len(findings)))


def cmd_probe(args):
    checks = select(load_manifest(args.manifest), args.only)
    runner, root, keep = make_runner(args)
    try:
        res = parallel(lambda c: observe(c, runner), checks, args.jobs)
        for c in checks:
            obs, text = res[c["id"]]
            if obs is None:
                print("##### %s  missing: %s" % (c["id"], c["file"]))
                continue
            print("##### %s  exit=%s  %.1fs" % (c["id"], obs["exit"], obs["seconds"]))
            lines = text.split("\n")
            if len(lines) > args.lines:
                lines = lines[: args.lines] + ["... (%d more lines)" % (len(lines) - args.lines)]
            print("\n".join(lines))
            for g in ("markers", "absent", "fixed"):
                if obs[g]:
                    print("  %s: %s" % (g, json.dumps(obs[g])))
    finally:
        cleanup(root, keep)


def cmd_record(args):
    checks = select(load_manifest(args.manifest), args.only)
    path = baseline_path(args)
    old = {}
    old_note = ""
    if args.only and os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        old = data.get("checks", {})
        old_note = data.get("note", "")
    runner, root, keep = make_runner(args)
    try:
        def twice(c):
            a, _ = observe(c, runner)
            if a is None:
                return None, None
            b, _ = observe(c, runner)
            return a, b
        res = parallel(twice, checks, args.jobs)
    finally:
        cleanup(root, keep)
    entries = dict(old)
    unstable = []
    missing = []
    for c in checks:
        a, b = res[c["id"]]
        if a is None or b is None:
            missing.append(c["id"])
            continue
        e = {
            "finding": c["finding"],
            "exit": a["exit"],
            "markers": a["markers"],
            "absent": a["absent"],
            "fixed": a["fixed"],
            "sha256": a["sha256"] if a["sha256"] == b["sha256"] else None,
        }
        if key_of(a) != key_of(b):
            e["unstable"] = True
            unstable.append(c["id"])
        entries[c["id"]] = e
    manifest_ids = {c["id"] for c in load_manifest(args.manifest)}
    entries = {k: entries[k] for k in sorted(entries, key=sort_key) if k in manifest_ids}
    out = {"platform": args.platform, "note": args.note if args.note is not None else old_note, "checks": entries}
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(out, f, indent=2, sort_keys=False)
        f.write("\n")
    print("recorded %d checks in %s (%d unstable%s)" % (
        len(checks) - len(missing), path, len(unstable), (": " + ", ".join(unstable)) if unstable else ""))
    if missing:
        print("skipped %d checks whose reproduction file is missing: %s" % (len(missing), ", ".join(missing)))


def sort_key(check_id):
    m = re.match(r"F(\d+)\.(.*)", check_id)
    return (int(m.group(1)), m.group(2)) if m else (10 ** 6, check_id)


def cmd_check(args):
    checks = select(load_manifest(args.manifest), args.only)
    fail_on = fail_on_classes(args.fail_on)
    path = baseline_path(args)
    if not os.path.exists(path):
        raise SystemExit("no baseline: %s (run record first)" % path)
    with open(path, encoding="utf-8") as f:
        base_all = json.load(f).get("checks", {})
    runner, root, keep = make_runner(args)
    t0 = time.time()
    try:
        def one(c):
            base = base_all.get(c["id"])
            obs, text = observe(c, runner)
            if obs is None:
                return "missing", ["reproduction file not found: " + c["file"]], None, ""
            cls, diffs = compare(c, base, obs)
            if cls in ("changed", "text-changed"):
                obs2, text2 = observe(c, runner)
                if obs2 is None:
                    return "missing", ["reproduction file not found: " + c["file"]], None, ""
                cls2, diffs2 = compare(c, base, obs2)
                if key_of(obs2) != key_of(obs):
                    return "unstable", ["flipped during check: " + "; ".join(diffs)], obs, text
                if cls == "text-changed" and obs2["sha256"] != obs["sha256"]:
                    # The text differs between two runs: it is not a reliable signal.
                    return "same", [], obs, text
                cls, diffs, obs, text = cls2, diffs2, obs2, text2
            if cls == "same" and base and base.get("unstable"):
                cls, diffs = "unstable", ["unstable in the baseline"]
            return cls, diffs, obs, text
        res = parallel(one, checks, args.jobs)
    finally:
        cleanup(root, keep)
    elapsed = time.time() - t0
    rows = []
    for c in checks:
        cls, diffs, obs, text = res[c["id"]]
        base = base_all.get(c["id"])
        if cls == "changed" and base and base.get("unstable"):
            cls = "unstable"
            diffs = ["unstable in the baseline: " + "; ".join(diffs)]
        note = "; ".join(diffs)
        if cls == "changed" and obs is not None:
            note = ("looks fixed: " if looks_fixed(c, obs) else "changed: ") + note
        head = None
        if cls == "changed" and text:
            head = "\n".join(text.split("\n")[:30])
        rows.append({"finding": c["finding"], "id": c["id"], "class": cls, "note": note,
                     "exit": obs["exit"] if obs else None, "seconds": obs["seconds"] if obs else 0,
                     "output_head": head})
    order = {k: i for i, k in enumerate(CLASSES)}
    rows.sort(key=lambda r: (order[r["class"]], r["finding"], r["id"]))
    counts = {k: sum(1 for r in rows if r["class"] == k) for k in order}
    md = report_markdown(rows, counts, args.platform, elapsed)
    print(table_text(rows, counts, elapsed))
    if args.report:
        with open(args.report, "w", encoding="utf-8") as f:
            f.write(md)
    if args.json:
        with open(args.json, "w", encoding="utf-8") as f:
            json.dump({"platform": args.platform, "seconds": round(elapsed, 1), "counts": counts,
                       "checks": rows}, f, indent=2)
            f.write("\n")
    return 1 if any(counts[k] for k in fail_on) else 0


def fail_on_classes(value):
    classes = [v.strip() for v in value.split(",") if v.strip()]
    bad = [v for v in classes if v not in CLASSES]
    if bad:
        raise SystemExit("--fail-on: unknown class %s (known: %s)" % (", ".join(bad), ", ".join(CLASSES)))
    return classes


def table_text(rows, counts, elapsed):
    out = []
    shown = [r for r in rows if r["class"] != "same"]
    if shown:
        w = max(len(r["id"]) for r in shown)
        for r in shown:
            out.append("%-6s %-*s %-12s %s" % ("F%d" % r["finding"], w, r["id"], r["class"], r["note"]))
    out.append("same %(same)d, changed %(changed)d, text-changed %(text-changed)d, "
               "unstable %(unstable)d, new %(new)d, missing %(missing)d" % counts + "; %d checks in %.0f s" % (len(rows), elapsed))
    return "\n".join(out)


def report_markdown(rows, counts, platform, elapsed):
    out = ["# Reproduction check (%s)" % platform, ""]
    if counts["changed"]:
        out.append("%d check(s) changed. A changed check is a fixed finding or a possible regression." % counts["changed"])
    else:
        out.append("No check changed.")
    out.append("")
    shown = [r for r in rows if r["class"] != "same"]
    if shown:
        out += ["| Finding | Check | Class | What differs |", "| --- | --- | --- | --- |"]
        for r in shown:
            out.append("| F%d | `%s` | %s | %s |" % (r["finding"], r["id"], r["class"], r["note"].replace("|", "\\|")))
        out.append("")
    out.append("Counts: same %(same)d, changed %(changed)d, text-changed %(text-changed)d, "
               "unstable %(unstable)d, new %(new)d, missing %(missing)d." % counts)
    out.append("Total %d checks in %.0f seconds." % (len(rows), elapsed))
    changed = [r for r in rows if r["class"] == "changed" and r["output_head"]]
    for r in changed:
        out += ["", "<details><summary>%s output (first lines)</summary>" % r["id"], "", "```text",
                r["output_head"].replace("```", "'''"), "```", "", "</details>"]
    same = [r["id"] for r in rows if r["class"] == "same"]
    if same:
        out += ["", "<details><summary>%d checks with the same result</summary>" % len(same), "",
                ", ".join(same), "", "</details>"]
    return "\n".join(out) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)

    def common(p, needs_build=True):
        p.add_argument("--manifest", default=DEFAULT_MANIFEST)
        p.add_argument("--only", help="comma separated findings (F97) or check ids (F97.slangi)")
        if needs_build:
            p.add_argument("--build", required=True, help="build folder with bin/ and lib/")
            p.add_argument("--repo", required=True, help="slang checkout (for include/)")
            p.add_argument("--jobs", type=int, default=2)
            p.add_argument("--keep", action="store_true", help="keep the temporary work folder")

    p = sub.add_parser("list")
    common(p, needs_build=False)
    p = sub.add_parser("probe")
    common(p)
    p.add_argument("--lines", type=int, default=80)
    for name in ("record", "check"):
        p = sub.add_parser(name)
        common(p)
        p.add_argument("--platform", required=True)
        p.add_argument("--baseline", help="baseline file (default formal/ci/baseline/<platform>.json)")
        if name == "record":
            p.add_argument("--note", help="text stored in the baseline, for example the commit")
        else:
            p.add_argument("--report", help="write a Markdown report")
            p.add_argument("--json", help="write a JSON report")
            p.add_argument("--fail-on", default="changed",
                           help="comma separated classes that make check exit 1 (default: changed)")
    args = ap.parse_args()
    if args.cmd == "list":
        cmd_list(args)
    elif args.cmd == "probe":
        cmd_probe(args)
    elif args.cmd == "record":
        cmd_record(args)
    else:
        sys.exit(cmd_check(args))


if __name__ == "__main__":
    main()

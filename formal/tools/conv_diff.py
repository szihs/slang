#!/usr/bin/env python3
"""Differential harness for implicit conversions, overload choice and operator result types.

The Lean oracle `conv-oracle` (formal/ConvOracle.lean) prints one JSON line per query with the
predictions of the implementation model (Slang/Conv/Impl.lean) and the spec model
(Slang/Conv/Spec.lean). This script compiles every query with the real `slangc`, records what
the compiler does, and compares it with both models.

Queries:
* conv: `To y = x;` for every ordered pair of scalar types, with `x` a parameter (non-literal)
  or a literal token;
* ovl:  `f(T1)` and `f(T2)` returning distinct structs, called with an `S` (variable or
  literal); the chosen overload is read from the type-mismatch diagnostic that names the
  return type, or the ambiguity error E39999;
* bin/un: result type of `a OP b` / `OP a`, read from a forced type mismatch against an empty
  struct;
* comp: scalar/vector/matrix shape conversions `vector<T,3> y = x;` and so on.

Usage:
    python3 -I conv_diff.py --slangc PATH --oracle PATH --work DIR [--jobs N] [--json OUT]
"""

import argparse
import collections
import concurrent.futures
import json
import os
import re
import subprocess
import sys

HDR = re.compile(r"^(error|warning)\[E(\d+)\]")
LOC = re.compile(r"^\s*-->\s*(\S+?):(\d+):(\d+)")
GOT = re.compile(r"got '([^']+)'")


def parse_diags(text, fname):
    """Map line number -> list of (severity, code, message) for diagnostics located in fname."""
    out = collections.defaultdict(list)
    cur = None
    for line in text.splitlines():
        m = HDR.match(line)
        if m:
            cur = {"sev": m.group(1), "code": int(m.group(2)), "line": None, "msg": ""}
            continue
        if cur is None:
            continue
        m = LOC.match(line)
        if m and cur["line"] is None:
            if os.path.basename(m.group(1)) == fname:
                cur["line"] = int(m.group(2))
            else:
                cur = None
            continue
        if cur["line"] is not None and "^" in line and not cur["msg"]:
            cur["msg"] = line.split("^")[-1].strip()
            out[cur["line"]].append((cur["sev"], cur["code"], cur["msg"]))
            cur = None
    return out


def compile_file(slangc, path):
    r = subprocess.run(
        [slangc, path, "-target", "spirv-asm", "-stage", "compute", "-entry", "main",
         "-o", path + ".spv"],
        capture_output=True, text=True)
    return r.stdout + r.stderr


def verdict(diags):
    errs = sorted({c for s, c, _ in diags if s == "error"})
    warns = sorted({c for s, c, _ in diags if s == "warning"})
    if errs:
        return "error:" + ",".join(map(str, errs))
    if warns:
        return "warn:" + ",".join(map(str, warns))
    return "ok"


def got_type(diags):
    """(type, warnings) from a forced mismatch, or ('error:CODES', []) when the expression failed."""
    warns = sorted(c for s, c, _ in diags if s == "warning")
    for s, c, msg in diags:
        if s == "error" and c == 30019:
            m = GOT.search(msg)
            if m:
                return m.group(1), warns
    errs = sorted({c for s, c, _ in diags if s == "error"})
    if errs:
        return "error:" + ",".join(map(str, errs)), warns
    return "noerror", warns


def shape_ty(shape, t):
    return {"s": t, "v3": f"vector<{t},3>", "v4": f"vector<{t},4>",
            "m22": f"matrix<{t},2,2>", "m33": f"matrix<{t},3,3>"}[shape]


class Batch:
    """One generated Slang file holding many independent queries, one per line."""

    def __init__(self, name, params):
        self.name = name
        self.params = params
        self.pre = ["struct Z_ {};", "struct R1_ {};", "struct R2_ {};"]
        self.body = []
        self.queries = []  # (line number, query)

    def add_pre(self, text):
        self.pre.append(text)

    def add(self, stmt, query):
        self.body.append(stmt)
        self.queries.append((None, query))

    def render(self):
        lines = list(self.pre)
        lines.append(f"void t_({self.params})")
        lines.append("{")
        start = len(lines) + 1
        for i, s in enumerate(self.body):
            lines.append("    " + s)
            self.queries[i] = (start + i, self.queries[i][1])
        lines.append("}")
        lines.append("void main() {}")
        return "\n".join(lines) + "\n"


def lit_value(tok):
    if tok.startswith("0x"):
        return int(tok, 16), "hex"
    if re.fullmatch(r"\d+(u|ll)?", tok):
        return int(re.sub(r"(u|ll)$", "", tok)), "dec"
    return None, None


RANGES = {
    "bool": None, "int8_t": (-128, 127), "int16_t": (-2**15, 2**15 - 1),
    "int": (-2**31, 2**31 - 1), "int64_t": (-2**63, 2**63 - 1),
    "uint8_t": (0, 255), "uint16_t": (0, 65535), "uint": (0, 2**32 - 1), "uint64_t": (0, 2**64 - 1),
    "half": (-2048, 2048), "float": (-2**24, 2**24), "double": (-2**53, 2**53),
}
WIDTH = {"int8_t": 8, "int16_t": 16, "int": 32, "int64_t": 64,
         "uint8_t": 8, "uint16_t": 16, "uint": 32, "uint64_t": 64}


def literal_lossless(tok, to):
    """Spec notion "literal with no precision loss" (expressions-conversions.md:287-293)."""
    v, base = lit_value(tok)
    if v is None or RANGES.get(to) is None:
        return False
    if base == "hex" and to in WIDTH:
        return v < (1 << WIDTH[to])  # only unset bits dropped
    lo, hi = RANGES[to]
    return lo <= v <= hi


def spec_expect_conv(q):
    """Expected observable verdict at a variable initialisation under the spec, or None when the
    cell is pending on an issue (intended behavior, not current)."""
    spec, pending, exempt = q["spec"], q["pending"], q["literalExempt"]
    is_lit = q["src"] != "var"
    if spec == "ok":
        return "ok"
    if spec == "notimplicit":
        return "error"
    if spec in ("optin", "argonly"):
        return "ok"
    if spec == "warn":
        if pending is not None:
            return None
        if is_lit and exempt and literal_lossless(q["src"], q["to"]):
            return "ok"
        return "warn"
    raise ValueError(spec)


def coarse(v):
    return v.split(":")[0]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--slangc", required=True)
    ap.add_argument("--oracle", required=True)
    ap.add_argument("--work", required=True)
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--json")
    ap.add_argument("--summary",
                    help="write the result of this run as JSON for gen_check.py: the number of comparisons, "
                         "and each observation that the model does not predict with its category")
    ap.add_argument("--order-fuzz", type=int, default=0,
                    help="instead of the model comparison, fuzz N overload sets over declaration orders")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--shapes", action="store_true",
                    help="instead of the scalar comparison, check binary-operator result types "
                         "over mixed scalar/vector/matrix operand shapes")
    args = ap.parse_args()
    os.makedirs(args.work, exist_ok=True)
    if args.order_fuzz:
        return run_order_fuzz(args)
    if args.shapes:
        return run_shapes(args)

    oracle = [json.loads(l) for l in subprocess.run(
        [args.oracle], capture_output=True, text=True, check=True).stdout.splitlines()]

    batches = {}

    def batch(key, params):
        if key not in batches:
            batches[key] = Batch(key, params)
        return batches[key]

    nfun = collections.Counter()
    for q in oracle:
        k = q["kind"]
        if k == "conv":
            if q["src"] == "var":
                b = batch(f"conv_var_{q['from']}", f"{q['from']} x")
                b.add(f"{q['to']} y{len(b.body)} = x;", q)
            else:
                b = batch(f"conv_lit_{q['to']}", "int unused_")
                b.add(f"{q['to']} y{len(b.body)} = {q['src']};", q)
        elif k == "ovl":
            key = f"ovl_{q['arg']}"
            params = "int unused_" if q["isLit"] else f"{q['arg']} x"
            b = batch(key, params)
            n = nfun[key]
            nfun[key] += 1
            b.add_pre(f"R1_ f{n}({q['t1']} p) {{ return {{}}; }} R2_ f{n}({q['t2']} p) {{ return {{}}; }}")
            arg = q["arg"] if q["isLit"] else "x"
            b.add(f"Z_ z{n} = f{n}({arg});", q)
            # Same pair declared in the opposite order, to check order independence.
            qr = dict(q, kind="ovlrev")
            br = batch("rev_" + key, params)
            br.add_pre(f"R2_ f{n}({q['t2']} p) {{ return {{}}; }} R1_ f{n}({q['t1']} p) {{ return {{}}; }}")
            br.add(f"Z_ z{n} = f{n}({arg});", qr)
        elif k == "bin":
            a, bb = q["a"], q["b"]
            alit = not re.fullmatch(r"[a-z0-9_]+_t|int|uint|bool|half|float|double", a)
            blit = not re.fullmatch(r"[a-z0-9_]+_t|int|uint|bool|half|float|double", bb)
            params = ["bool c"]
            if not alit:
                params.append(f"{a} a")
            if not blit:
                params.append(f"{bb} b")
            key = f"bin_{a}_{bb}".replace(".", "p")
            bt = batch(key, ", ".join(params))
            ea = a if alit else "a"
            eb = bb if blit else "b"
            expr = f"c ? {ea} : {eb}" if q["op"] == "?:" else f"{ea} {q['op']} {eb}"
            bt.add(f"Z_ z{len(bt.body)} = {expr};", q)
        elif k == "un":
            bt = batch(f"un_{q['a']}", f"{q['a']} a")
            bt.add(f"Z_ z{len(bt.body)} = {q['op']}a;", q)
        elif k == "comp":
            ft = shape_ty(q["fromShape"], q["from"])
            tt = shape_ty(q["toShape"], q["to"])
            bt = batch(f"comp_{q['fromShape']}_{q['from']}", f"{ft} x")
            bt.add(f"{tt} y{len(bt.body)} = x;", q)

    def run(b):
        fname = b.name + ".slang"
        path = os.path.join(args.work, fname)
        with open(path, "w") as f:
            f.write(b.render())
        return b, parse_diags(compile_file(args.slangc, path), fname)

    results = []
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as ex:
        for b, diags in ex.map(run, batches.values()):
            for line, q in b.queries:
                d = diags.get(line, [])
                if q["kind"] in ("conv", "comp"):
                    q["obs"] = verdict(d)
                elif q["kind"] in ("ovl", "ovlrev"):
                    t, w = got_type(d)
                    q["obs"] = {"R1_": "first", "R2_": "second"}.get(t, t)
                    if q["obs"].startswith("error:39999"):
                        q["obs"] = "ambiguous"
                    q["obsWarns"] = w
                else:
                    t, w = got_type(d)
                    q["obs"] = t
                    q["obsWarns"] = w
                q["file"] = os.path.join(args.work, b.name + ".slang")
                q["line"] = line
                results.append(q)

    # ---- comparison -------------------------------------------------------------------
    tot = collections.Counter()
    impl_dis = collections.defaultdict(list)
    spec_dis = collections.defaultdict(list)
    for q in results:
        k = q["kind"]
        tot[k] += 1
        if k in ("conv", "comp"):
            if q["obs"] != q["impl"]:
                impl_dis[k].append(q)
            if k == "conv":
                e = spec_expect_conv(q)
                if e is None:
                    tot["conv_pending"] += 1
                    if coarse(q["obs"]) == "warn":
                        tot["conv_pending_already_warns"] += 1
                elif e != coarse(q["obs"]):
                    spec_dis["conv"].append(q)
        elif k in ("ovl", "ovlrev"):
            if q["obs"] != q["impl"]:
                impl_dis[k].append(q)
        else:
            im = q["impl"]
            obs_t = q["obs"]
            if "type" in im:
                ok = obs_t == im["type"] and sorted(q["obsWarns"]) == sorted(im["warns"])
            else:
                ok = obs_t.startswith(f"error:{im['error']}") or obs_t == f"error:{im['error']}"
            if not ok:
                impl_dis[k].append(q)
            sp = q["spec"]
            if obs_t.startswith("error") or obs_t == "noerror":
                sok = "none" in sp
            elif "exact" in sp:
                sok = sp["exact"] == obs_t
            elif "oneOf" in sp:
                sok = obs_t in sp["oneOf"]
            else:
                sok = False
            if not sok:
                spec_dis[k].append(q)

    print("== totals ==")
    for k in sorted(tot):
        print(f"  {k}: {tot[k]}")
    print("== disagreements with the implementation model ==")
    for k in sorted(impl_dis):
        print(f"  {k}: {len(impl_dis[k])}")
        for q in impl_dis[k][:400]:
            print("    ", json.dumps({x: q[x] for x in q if x not in ("file",)}))
    print("== disagreements with the spec model ==")
    for k in sorted(spec_dis):
        print(f"  {k}: {len(spec_dis[k])}")
        for q in spec_dis[k][:400]:
            print("    ", json.dumps({x: q[x] for x in q if x not in ("file",)}))
    if args.json:
        with open(args.json, "w") as f:
            json.dump(results, f, indent=1)
    if args.summary:
        ident = ("src", "from", "to", "arg", "isLit", "t1", "t2", "op", "a", "b", "fromShape", "toShape")
        items, details = {}, {}
        for k in impl_dis:
            for q in impl_dis[k]:
                key = k + " " + " ".join(f"{x}={q[x]}" for x in ident if x in q)
                items[key] = k
                details[key] = f"model {json.dumps(q['impl'])}, slangc {q['obs']}"
        with open(args.summary, "w") as f:
            json.dump({"total": len(results), "classes": {"agree": len(results) - len(items), "differs": len(items)},
                       "items": items, "details": details}, f, indent=1, sort_keys=True)


# ---------------------------------------------------------------------------------------------
# Declaration-order fuzzing of overload resolution (second pass, part A).
#
# Each overload set is 3 or 4 candidates for one name, drawn from a pool that mixes the features
# CompareOverloadCandidates looks at (slang-check-overload.cpp:2284-2417). Every candidate
# returns its own struct so the chosen one can be read from a forced type mismatch. Every
# permutation of the declaration order is compiled; a set whose outcome differs between
# permutations is order dependent.

FREE_POOL = [
    "R{i} f(int x) {{ return {{}}; }}",
    "R{i} f(uint x) {{ return {{}}; }}",
    "R{i} f(int16_t x) {{ return {{}}; }}",
    "R{i} f(int8_t x) {{ return {{}}; }}",
    "R{i} f(int64_t x) {{ return {{}}; }}",
    "R{i} f(float x) {{ return {{}}; }}",
    "R{i} f(double x) {{ return {{}}; }}",
    "R{i} f<T>(T x) {{ return {{}}; }}",
    "R{i} f<T : __BuiltinIntegerType>(T x) {{ return {{}}; }}",
    "R{i} f<T : IArithmetic>(T x) {{ return {{}}; }}",
    "R{i} f<T : __BuiltinFloatingPointType>(T x) {{ return {{}}; }}",
    "R{i} f(int x, int y = 0) {{ return {{}}; }}",
    "R{i} f(float x, int y = 0) {{ return {{}}; }}",
    "R{i} f(int x, int y) {{ return {{}}; }}",
    "R{i} f<T>(T x, T y) {{ return {{}}; }}",
    "[OverloadRank(1)] R{i} f(int16_t x) {{ return {{}}; }}",
    "[OverloadRank(1)] R{i} f<T>(T x) {{ return {{}}; }}",
    "[OverloadRank(-1)] R{i} f(uint x) {{ return {{}}; }}",
    "export R{i} f(int16_t x) {{ return {{}}; }}",
    "extern R{i} f(int8_t x);",
    "namespace N{i} {{ R{i} f(int x) {{ return {{}}; }} }} using namespace N{i};",
    "namespace N{i} {{ R{i} f<T>(T x) {{ return {{}}; }} }} using namespace N{i};",
]
FREE_CALLS = ["f(i)", "f(1)", "f(u)", "f(h)", "f(i, i)", "f(s)"]

MEMBER_POOL = [
    ("in", "R{i} f(int x) {{ return {{}}; }}"),
    ("in", "R{i} f(uint x) {{ return {{}}; }}"),
    ("in", "R{i} f<T>(T x) {{ return {{}}; }}"),
    ("in", "[OverloadRank(1)] R{i} f(int16_t x) {{ return {{}}; }}"),
    ("in", "static R{i} f(float x) {{ return {{}}; }}"),
    ("ext", "extension S {{ R{i} f(int x) {{ return {{}}; }} }}"),
    ("ext", "extension S {{ R{i} f(int16_t x) {{ return {{}}; }} }}"),
    ("ext", "extension S {{ R{i} f<T>(T x) {{ return {{}}; }} }}"),
    ("ext", "extension<T : IFoo> T {{ R{i} f(int x) {{ return {{}}; }} }}"),
    ("ext", "extension<T : IFoo> T {{ R{i} f<U>(U x) {{ return {{}}; }} }}"),
    ("ext", "extension<T : IFoo> T {{ R{i} f(uint x) {{ return {{}}; }} }}"),
]
MEMBER_CALLS = ["s.f(i)", "s.f(1)", "s.f(u)", "s.f(h)"]


def fuzz_programs(rng, nsets):
    sets = []
    for n in range(nsets):
        member = rng.random() < 0.35
        k = rng.choice([3, 4])
        if member:
            picks = rng.sample(range(len(MEMBER_POOL)), k)
            calls = MEMBER_CALLS
        else:
            picks = rng.sample(range(len(FREE_POOL)), k)
            calls = FREE_CALLS
        sets.append((member, picks, calls))
    return sets


def render_fuzz(member, picks, calls, perm):
    rs = "".join(f"struct R{i} {{}}; " for i in range(len(picks)))
    pre = ["struct Z_ {};", rs, "interface IFoo {}"]
    if member:
        inner = [MEMBER_POOL[picks[j]][1].format(i=j) for j in perm if MEMBER_POOL[picks[j]][0] == "in"]
        outer = [MEMBER_POOL[picks[j]][1].format(i=j) for j in perm if MEMBER_POOL[picks[j]][0] == "ext"]
        # Inner members follow the permutation inside the struct; extensions follow it outside.
        body = ["struct S : IFoo { " + " ".join(inner) + " }"] + outer
        call = ["void t_(S s, int i, uint u, half h) {"]
    else:
        body = [FREE_POOL[picks[j]].format(i=j) for j in perm]
        call = ["void t_(int i, uint u, half h, int16_t s) {"]
    lines = pre + body + call
    first_call = len(lines) + 1
    for k, c in enumerate(calls):
        lines.append(f"    Z_ z{k} = {c};")
    lines += ["}", "void main() {}"]
    return "\n".join(lines) + "\n", first_call


def fuzz_outcome(diags):
    for s, c, msg in diags:
        m = GOT.search(msg)
        if s == "error" and c == 30019 and m:
            return m.group(1)
    for s, c, msg in diags:
        if s == "error" and "ambiguous" in msg:
            return "ambiguous"
    errs = sorted({c for s, c, _ in diags if s == "error"})
    return "error:" + ",".join(map(str, errs)) if errs else "none"


# ---------------------------------------------------------------------------
# Mixed-shape operator mode (--shapes).
#
# The model for `a OP b` over builtin scalar/vector/matrix operands is the builtin fast path,
# `getBuiltinArithmeticCommonType` (slang-check-expr.cpp:5254-5316): the element type is the
# scalar result the conversions model already predicts for the element pair (Impl.binResult,
# exported by conv-oracle as kind "bin"), and the shape is the broadcast of the two shapes:
# scalar with anything gives the other shape, vector with vector needs equal size, matrix with
# matrix needs equal extents, and vector with matrix is not a fast-path pair. Pairs the fast
# path rejects fall back to overload resolution over the core-module generics; the model
# predicts nothing for them and the harness records what slangc does.

SHAPE_ELEMS = ["bool", "int", "uint", "int16_t", "half", "float", "double"]
SHAPES = ["s", "v3", "v4", "m22", "m33"]
SHAPE_OPS = ["+", "*", "/", "%", "<", "==", "&", "<<", "?:"]


def shape_broadcast(sa, sb):
    """Result shape of the builtin fast path, or None when it rejects the pair."""
    if sa == "s":
        return sb
    if sb == "s":
        return sa
    if sa == sb:
        return sa
    return None


def got_shape_type(diags):
    """(type, warnings) for a shape query. The result type is read only from the forced
    mismatch against `Z_`; any other error on the line (for example an operand that the chosen
    overload could not accept) makes the outcome an error, even if a result type was reported."""
    warns = sorted(c for s, c, _ in diags if s == "warning")
    result = None
    others = set()
    for s, c, msg in diags:
        if s != "error":
            continue
        if c == 30019 and "type 'Z_'" in msg:
            m = GOT.search(msg)
            result = m.group(1) if m else None
        else:
            others.add(c)
    if others:
        return "error:" + ",".join(map(str, sorted(others))), warns
    if result:
        return result, warns
    return "noerror", warns


def run_shapes(args):
    oracle = {}
    for l in subprocess.run([args.oracle], capture_output=True, text=True,
                            check=True).stdout.splitlines():
        d = json.loads(l)
        if d["kind"] == "bin":
            oracle[(d["op"], d["a"], d["b"])] = d["impl"]
    queries = []
    for op in SHAPE_OPS:
        for sa in SHAPES:
            for sb in SHAPES:
                for ea in SHAPE_ELEMS:
                    for eb in SHAPE_ELEMS:
                        queries.append((op, sa, ea, sb, eb))
    params = ", ".join(f"{shape_ty(sh, e)} {sh}_{e.replace('_t', '')}"
                       for sh in SHAPES for e in SHAPE_ELEMS) + ", bool c_"
    per = 400
    jobs = []
    for i in range(0, len(queries), per):
        b = Batch(f"shp{i // per}", params)
        for (op, sa, ea, sb, eb) in queries[i:i + per]:
            x = f"{sa}_{ea.replace('_t', '')}"
            y = f"{sb}_{eb.replace('_t', '')}"
            e = f"(c_ ? {x} : {y})" if op == "?:" else f"({x} {op} {y})"
            b.add(f"{{ Z_ z = {e}; }}", (op, sa, ea, sb, eb))
        jobs.append(b)

    def run(b):
        path = os.path.join(args.work, b.name + ".slang")
        with open(path, "w") as f:
            f.write(b.render())
        out = compile_file(args.slangc, path)
        return b, parse_diags(out, b.name + ".slang"), out

    results = {}
    crashes = []
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as ex:
        for b, diags, out in ex.map(run, jobs):
            if "internal compiler error" in out or "assert" in out.lower() or not diags:
                crashes.append((b.name, out[-400:]))
            for line, q in b.queries:
                results[q] = got_shape_type(diags.get(line, []))

    elem_op = {"==": "<"}
    stats = collections.Counter()
    rows = []
    for q, (got, warns) in results.items():
        op, sa, ea, sb, eb = q
        shp = shape_broadcast(sa, sb)
        impl = oracle.get((elem_op.get(op, op), ea, eb))
        if shp is None or impl is None:
            pred = None
        elif "error" in impl:
            pred = "error"
        else:
            el = "bool" if op in ("<", "==") else impl["type"]
            pred = shape_ty(shp, el)
        g = got if not got.startswith("error") else "error"
        p = pred if pred is None or not pred.startswith("error") else "error"
        status = "unpredicted" if pred is None else ("agree" if p == g else "DISAGREE")
        stats[status] += 1
        rows.append({"op": op, "a": shape_ty(sa, ea), "b": shape_ty(sb, eb), "got": got,
                     "warns": warns, "pred": pred, "status": status})

    # Operand-order symmetry: a OP b against b OP a (excluding the non-commutative
    # shift whose result follows the left operand by definition).
    asym = []
    for (op, sa, ea, sb, eb), (got, warns) in results.items():
        if op in ("<<",) or (sa, ea) >= (sb, eb):
            continue
        g2, w2 = results[(op, sb, eb, sa, ea)]
        if got != g2 or warns != w2:
            asym.append({"op": op, "a": shape_ty(sa, ea), "b": shape_ty(sb, eb),
                         "ab": [got, warns], "ba": [g2, w2]})

    # Shape-family asymmetry (the F34 pattern): the scalar-with-vector form against the
    # scalar-with-matrix form for the same elements and operator.
    fam = []
    for (op, sa, ea, sb, eb), (got, warns) in results.items():
        if sa == "s" and sb == "v3":
            g2, w2 = results[(op, "s", ea, "m33", eb)]
            okv = not got.startswith("error")
            okm = not g2.startswith("error")
            if okv != okm or warns != w2:
                fam.append({"op": op, "a": ea, "b": eb, "vec": [got, warns], "mat": [g2, w2]})

    print(f"shape queries: {len(results)} in {len(jobs)} files; crashes: {len(crashes)}")
    for k, v in sorted(stats.items()):
        print(f"  {k}: {v}")
    print(f"operand-order asymmetries: {len(asym)}")
    print(f"scalar-op-vector vs scalar-op-matrix differences: {len(fam)}")
    for c in crashes:
        print("CRASH", c)
    if args.json:
        with open(args.json, "w") as f:
            json.dump({"rows": rows, "asym": asym, "family": fam, "crashes": crashes}, f,
                      indent=1)
    return 0


def run_order_fuzz(args):
    import itertools
    import random
    rng = random.Random(args.seed)
    sets = fuzz_programs(rng, args.order_fuzz)
    jobs = []
    for si, (member, picks, calls) in enumerate(sets):
        for perm in itertools.permutations(range(len(picks))):
            jobs.append((si, perm))

    def run(job):
        si, perm = job
        member, picks, calls = sets[si]
        src, first = render_fuzz(member, picks, calls, perm)
        fname = f"ofz_{si}_{''.join(map(str, perm))}.slang"
        path = os.path.join(args.work, fname)
        with open(path, "w") as f:
            f.write(src)
        r = subprocess.run(
            [args.slangc, path, "-target", "spirv-asm", "-stage", "compute", "-entry", "main",
             "-o", path + ".spv"], capture_output=True, text=True)
        out = r.stdout + r.stderr
        crash = r.returncode < 0 or "assert" in out.lower() or "internal compiler error" in out.lower()
        diags = parse_diags(out, fname)
        call_lines = set(range(first, first + len(calls)))
        # Errors outside the call lines (redeclaration conflicts and the like) make the set invalid.
        bad = any(sv == "error" for ln, ds in diags.items() if ln not in call_lines for sv, _, _ in ds)
        outs = [fuzz_outcome(diags.get(first + k, [])) for k in range(len(calls))]
        return si, perm, (outs, bad), crash, path

    by_set = collections.defaultdict(dict)
    invalid = set()
    crashes = []
    with concurrent.futures.ThreadPoolExecutor(args.jobs) as ex:
        for si, perm, (outs, bad), crash, path in ex.map(run, jobs):
            by_set[si][perm] = outs
            if bad:
                invalid.add(si)
            if crash:
                crashes.append(path)
    dep = []
    for si, perms in by_set.items():
        if si in invalid:
            continue
        member, picks, calls = sets[si]
        for k, c in enumerate(calls):
            outs = collections.Counter(v[k] for v in perms.values())
            # an outcome naming R<j> is reported by candidate index, which is order independent
            if len(outs) > 1:
                dep.append((si, c, dict(outs), {p: v[k] for p, v in perms.items()}))
    print(f"== order fuzz: {len(sets)} sets, {len(jobs)} compiled permutations, "
          f"{sum(len(s[2]) for s in sets)} calls per permutation set")
    print(f"   sets with declaration errors (excluded): {len(invalid)}; valid sets: {len(sets) - len(invalid)}, "
          f"valid permutations: {sum(len(by_set[si]) for si in by_set if si not in invalid)}")
    print(f"   crashes/asserts: {len(crashes)}")
    for c in crashes[:20]:
        print("    ", c)
    print(f"   order-dependent calls: {len(dep)}")
    for si, c, outs, detail in dep:
        member, picks, calls = sets[si]
        pool = MEMBER_POOL if member else FREE_POOL
        decls = [(pool[p][1] if member else pool[p]).format(i=j) for j, p in enumerate(picks)]
        print(f"   set {si} call {c}: {outs}")
        for d in decls:
            print("       ", d)
        for p, o in sorted(detail.items()):
            print("         order", p, "->", o)


if __name__ == "__main__":
    sys.exit(main())

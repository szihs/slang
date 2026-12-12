#!/usr/bin/env python3
"""Differential harness for Slang's compile-time floating-point folding and rewrites.

Every case is an operation on IEEE 754 operands (special and ordinary values). Each case is
compiled in several variants:

  F   all operands are literals, so SCCP and the peephole pass can fold the expression;
  R   all operands come from `opq`, a loop that SCCP cannot see through, so the operation
      is computed at run time;
  M1  the first operand is run time and the second a literal (peephole rewrites such as
      `x + 0.0` and `x * 1.0` fire here);
  M2  the first operand is a literal and the second run time;
  S   one run-time value used for both operands (`x - x`).

and run on two targets: the CPU executable target (`slangc -target exe`) and the bytecode
interpreter (`slangi`). The printed result bits are compared with the bit-pattern IEEE model
in formal/ (`lake exe float-oracle`, Slang/Float/IEEE.lean). Every mode runs with
`-fp-mode precise`, `-fp-mode fast` and the default.

A second pass checks the text of folded literals: it compiles kernels that store folded
results to buffers, for HLSL, GLSL, C++, CUDA, Metal, WGSL and SPIR-V, parses each stored
literal back to bits and compares with the folded value. HLSL is also passed through DXC and
GLSL through glslangValidator + spirv-dis, so that the bits are the ones a real downstream
compiler reads.

Usage: python3 -I formal/tools/float_diff.py [--quick] [--modes precise,fast,default]
       [--json out.json] [--keep DIR]
"""

import argparse
import fractions
import json
import math
import os
import re
import struct
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FORMAL = os.path.join(ROOT, "formal")
SLANGC = os.path.join(ROOT, "build", "Debug", "bin", "slangc")
SLANGI = os.path.join(ROOT, "build", "Debug", "bin", "slangi")
LIBDIR = os.path.join(ROOT, "build", "Debug", "lib")
ORACLE = os.path.join(FORMAL, ".lake", "build", "bin", "float-oracle")

# ---------------------------------------------------------------------------------------------
# Formats and values

FMT = {
    "s": dict(e=8, m=23, w=32, suffix="f", ty="float"),
    "h": dict(e=5, m=10, w=16, suffix="h", ty="half"),
    "d": dict(e=11, m=52, w=64, suffix="L", ty="double"),
}

VAL32 = {
    "+0": 0x00000000, "-0": 0x80000000, "1": 0x3F800000, "-1": 0xBF800000,
    "1.5": 0x3FC00000, "3": 0x40400000, "5": 0x40A00000, "0.1": 0x3DCCCCCD,
    "minsub": 0x00000001, "-minsub": 0x80000001, "maxsub": 0x007FFFFF,
    "minnorm": 0x00800000, "max": 0x7F7FFFFF, "-max": 0xFF7FFFFF,
    "inf": 0x7F800000, "-inf": 0xFF800000, "nan": 0x7FC00000, "-nan": 0xFFC00000,
    "2^24": 0x4B800000, "1+ulp": 0x3F800001, "2^31": 0x4F000000, "-2^31": 0xCF000000,
    "2^32": 0x4F800000, "-0.5": 0xBF000000, "65520": 0x477FF000, "1e-5": 0x3727C5AC,
}
VAL16 = {
    "+0": 0x0000, "-0": 0x8000, "1": 0x3C00, "-1": 0xBC00, "1.5": 0x3E00, "3": 0x4200,
    "minsub": 0x0001, "maxsub": 0x03FF, "minnorm": 0x0400, "max": 0x7BFF, "-max": 0xFBFF,
    "inf": 0x7C00, "-inf": 0xFC00, "nan": 0x7E00, "1+ulp": 0x3C01, "0.1": 0x2E66,
}
VAL64 = {
    "+0": 0, "-0": 0x8000000000000000, "1": 0x3FF0000000000000, "-1": 0xBFF0000000000000,
    "3": 0x4008000000000000, "0.1": 0x3FB999999999999A, "minsub": 1,
    "minnorm": 0x0010000000000000, "max": 0x7FEFFFFFFFFFFFFF, "inf": 0x7FF0000000000000,
    "-inf": 0xFFF0000000000000, "nan": 0x7FF8000000000000, "1+ulp": 0x3FF0000000000001,
    "2^53": 0x4340000000000000,
}
VALS = {"s": VAL32, "h": VAL16, "d": VAL64}


def fields(fmt, bits):
    f = FMT[fmt]
    s = bits >> (f["e"] + f["m"])
    be = (bits >> f["m"]) & ((1 << f["e"]) - 1)
    fr = bits & ((1 << f["m"]) - 1)
    return s, be, fr


def is_nan(fmt, bits):
    _, be, fr = fields(fmt, bits)
    return be == (1 << FMT[fmt]["e"]) - 1 and fr != 0


def exact_value(fmt, bits):
    """The exact value of a finite pattern as a Fraction, or 'inf', '-inf', 'nan'."""
    f = FMT[fmt]
    s, be, fr = fields(fmt, bits)
    if be == (1 << f["e"]) - 1:
        if fr:
            return "nan"
        return "-inf" if s else "inf"
    bias = (1 << (f["e"] - 1)) - 1
    if be == 0:
        v = fractions.Fraction(fr) * fractions.Fraction(2) ** (1 - bias - f["m"])
    else:
        v = fractions.Fraction(fr + (1 << f["m"])) * fractions.Fraction(2) ** (be - bias - f["m"])
    return -v if s else v


def round_fraction(fmt, v, negzero=False):
    """Round a Fraction to nearest-even bits of `fmt` (the reading of a decimal literal)."""
    f = FMT[fmt]
    sign = 1 if (v < 0 or (v == 0 and negzero)) else 0
    a = abs(v)
    signbit = sign << (f["e"] + f["m"])
    if a == 0:
        return signbit
    bias = (1 << (f["e"] - 1)) - 1
    qmin = 1 - bias - f["m"]
    # exponent of the leading bit
    L = a.numerator.bit_length() - a.denominator.bit_length()
    if fractions.Fraction(2) ** L > a:
        L -= 1
    while fractions.Fraction(2) ** (L + 1) <= a:
        L += 1
    q = max(L - f["m"], qmin)
    scaled = a / fractions.Fraction(2) ** q
    t = scaled.numerator // scaled.denominator
    r = scaled - t
    if r > fractions.Fraction(1, 2) or (r == fractions.Fraction(1, 2) and t % 2 == 1):
        t += 1
    if t == 1 << (f["m"] + 1):
        t >>= 1
        q += 1
    if t < (1 << f["m"]):
        return signbit | t
    be = q + f["m"] + bias
    if be >= (1 << f["e"]) - 1:
        return signbit | (((1 << f["e"]) - 1) << f["m"])
    return signbit | (be << f["m"]) | (t - (1 << f["m"]))


def literal(fmt, bits):
    """Slang source text that the lexer reads as exactly `bits` (a literal, or a literal
    expression that SCCP folds, for NaN and infinities)."""
    f = FMT[fmt]
    sfx = f["suffix"]
    v = exact_value(fmt, bits)
    s = bits >> (f["e"] + f["m"])
    if v == "nan":
        return f"(-(0.0{sfx}/0.0{sfx}))" if s else f"(0.0{sfx}/0.0{sfx})"
    if v in ("inf", "-inf"):
        return f"({'-' if s else ''}1.0{sfx}/0.0{sfx})"
    if v == 0:
        return f"(-0.0{sfx})" if s else f"0.0{sfx}"
    if fmt == "s":
        txt = "%.9g" % float(v)
    else:
        txt = repr(float(v))  # exact for half and double values
    if "." not in txt and "e" not in txt and "inf" not in txt:
        txt += ".0"
    return f"({txt}{sfx})"


def runtime(fmt, bits):
    if fmt == "s":
        return f"R(0x{bits:08x}u)"
    if fmt == "h":
        return f"RH(0x{bits:04x}u)"
    return f"RD(0x{bits:016x}ull)"


# ---------------------------------------------------------------------------------------------
# Cases

BIN_ARITH = {"add": "({a} + {b})", "sub": "({a} - {b})", "mul": "({a} * {b})", "div": "({a} / {b})"}
BIN_MOD = {"fmod": "({a} % {b})"}
CMP = {
    "eq": "({a} == {b})", "ne": "({a} != {b})", "lt": "({a} < {b})", "le": "({a} <= {b})",
    "gt": "({a} > {b})", "ge": "({a} >= {b})", "not_lt": "(!({a} < {b}))",
}
MINMAX = {"min": "min({a}, {b})", "max": "max({a}, {b})"}
UNARY_F = {"neg": "(-{a})", "abs": "abs({a})"}
UNARY_OTHER = {
    "sign": ("int(sign({a}))", "i"), "toBool": ("bool({a})", "b"),
    "toI32": ("int({a})", "i"), "toU32": ("uint({a})", "u"),
    "toH": ("half({a})", "h"), "toD": ("double({a})", "d"),
}

# Operations the interpreter cannot run (it reports E41011 or lacks a handler).
SLANGI_UNSUPPORTED = {"min", "max", "clamp", "abs", "fmodfn", "toH"}


class Case:
    def __init__(self, cid, fmt, op, operands, template, rkind, variants):
        self.cid = cid
        self.fmt = fmt
        self.op = op
        self.operands = operands
        self.template = template
        self.rkind = rkind  # 's' 'h' 'd' float results, 'b' bool, 'i' int, 'u' uint
        self.variants = variants

    def expr(self, variant):
        args = []
        for i, b in enumerate(self.operands):
            rt = variant == "R" or (variant == "M1" and i == 0) or (variant == "M2" and i == 1)
            if variant == "S":
                rt = True
            args.append(runtime(self.fmt, b) if rt else literal(self.fmt, b))
        if variant == "S":
            return f"selfop_{self.fmt}_{self.op}({runtime(self.fmt, self.operands[0])})"
        names = dict(zip("abc", args))
        return self.template.format(**names)

    def oracle_line(self):
        ops = {"fmodfn": "fmod", "subself": "sub", "divself": "div", "addself": "add"}
        op = ops.get(self.op, self.op)
        w = FMT[self.fmt]["w"] // 4
        return f"{self.fmt} {op} " + " ".join(f"0x{b:0{w}x}" for b in self.operands)


def build_cases(quick):
    cases = []

    def add(fmt, op, operands, template, rkind, variants):
        cases.append(Case(len(cases), fmt, op, operands, template, rkind, variants))

    v32 = list(VAL32.values())
    if quick:
        v32 = [VAL32[k] for k in ("+0", "-0", "1", "-1", "3", "minsub", "max", "inf", "-inf", "nan", "-nan", "2^31")]
    for a in v32:
        for b in v32:
            for op, t in BIN_ARITH.items():
                add("s", op, [a, b], t, "s", ["F", "R", "M1", "M2"])
            for op, t in BIN_MOD.items():
                add("s", op, [a, b], t, "s", ["F", "R"])
            add("s", "fmodfn", [a, b], "fmod({a}, {b})", "s", ["F", "R"])
            for op, t in CMP.items():
                add("s", op, [a, b], t, "b", ["F", "R"])
            for op, t in MINMAX.items():
                add("s", op, [a, b], t, "s", ["F", "R"])
    for a in v32:
        for op, t in UNARY_F.items():
            add("s", op, [a], t, "s", ["F", "R"])
        for op, (t, k) in UNARY_OTHER.items():
            add("s", op, [a], t, k, ["F", "R"])
        for op in ("subself", "divself", "addself"):
            add("s", op, [a, a], "", "s", ["S"])
        for lo, hi in ((VAL32["-1"], VAL32["1"]), (VAL32["+0"], VAL32["1"]), (VAL32["-0"], VAL32["+0"])):
            add("s", "clamp", [a, lo, hi], "clamp({a}, {b}, {c})", "s", ["F", "R"])
    v16 = list(VAL16.values())
    v64 = list(VAL64.values())
    if quick:
        v16 = v16[:8]
        v64 = v64[:8]
    for a in v16:
        for b in v16:
            for op, t in BIN_ARITH.items():
                add("h", op, [a, b], t, "h", ["F", "R"])
    for a in v64:
        for b in v64:
            for op, t in BIN_ARITH.items():
                add("d", op, [a, b], t, "d", ["F", "R"])
            add("d", "fmod", [a, b], "({a} % {b})", "d", ["F", "R"])
    # int -> float conversions (int32 and uint32 operands as bits)
    for n in (0, 1, 0xFFFFFFFF, 0x7FFFFFFF, 0x80000000, 16777217, 0xFEFFFFFF, 0x01000003, 33554435):
        add("s", "ofI32", [n], "float(int({a}))", "s", ["F", "R"])
        add("s", "ofU32", [n], "float(uint({a}))", "s", ["F", "R"])
    return cases


def int_operand_expr(case, variant):
    n = case.operands[0]
    if variant == "F":
        return f"0x{n:08x}u"
    return f"opq(0x{n:08x}u)"


def case_expr(case, variant):
    if case.op in ("ofI32", "ofU32"):
        return case.template.format(a=int_operand_expr(case, variant))
    return case.expr(variant)


def print_stmt(case, variant):
    e = case_expr(case, variant)
    tag = f"{case.cid} {variant}"
    k = case.rkind
    if k == "s":
        return f'printf("{tag} %u\\n", bit_cast<uint>({e}));'
    if k == "h":
        return f'printf("{tag} %u\\n", uint(bit_cast<uint16_t>({e})));'
    if k == "d":
        return f'{{ uint64_t _t = bit_cast<uint64_t>({e}); printf("{tag} %u %u\\n", uint(_t >> 32), uint(_t & 0xffffffffull)); }}'
    if k == "b":
        return f'printf("{tag} %u\\n", ({e}) ? 1u : 0u);'
    if k == "i":
        return f'printf("{tag} %d\\n", {e});'
    if k == "u":
        return f'printf("{tag} %u\\n", {e});'
    raise ValueError(k)


PRELUDE = """
uint opq(uint v) { uint r = 0u; for (int i = 0; i < 2; i++) { if (i == 1) r = v; } return r; }
uint64_t opq64(uint64_t v) { uint64_t r = 0ull; for (int i = 0; i < 2; i++) { if (i == 1) r = v; } return r; }
float R(uint b) { return bit_cast<float>(opq(b)); }
half RH(uint b) { return bit_cast<half>(uint16_t(opq(b))); }
double RD(uint64_t b) { return bit_cast<double>(opq64(b)); }
float selfop_s_subself(float x) { return x - x; }
float selfop_s_divself(float x) { return x / x; }
float selfop_s_addself(float x) { return x + x; }
"""


def make_program(stmts, target):
    body = "\n    ".join(stmts)
    if target in ("exe", "cppclang"):
        return PRELUDE + "\nexport __extern_cpp int main()\n{\n    " + body + "\n    return 0;\n}\n"
    return PRELUDE + "\nvoid main()\n{\n    " + body + "\n}\n"


def run(cmd, env=None, timeout=900):
    p = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=timeout)
    return p.returncode, p.stdout, p.stderr


def parse_output(text, cases_by_id):
    res = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 3 or not parts[0].isdigit():
            continue
        cid = int(parts[0])
        var = parts[1]
        c = cases_by_id.get(cid)
        if c is None:
            continue
        try:
            if c.rkind == "d":
                val = (int(parts[2]) << 32) | int(parts[3])
            else:
                val = int(parts[2])
        except (ValueError, IndexError):
            continue
        res[(cid, var)] = val
    return res


def run_chunk(cases, target, mode, workdir, tag):
    stmts = []
    for c in cases:
        for v in c.variants:
            if target == "slangi" and (c.op in SLANGI_UNSUPPORTED or c.fmt == "h"):
                continue
            stmts.append(print_stmt(c, v))
    if not stmts:
        return "", ""
    src = os.path.join(workdir, f"{tag}.slang")
    with open(src, "w") as fh:
        fh.write(make_program(stmts, target))
    mode_args = [] if mode == "default" else ["-fp-mode", mode]
    env = dict(os.environ, DYLD_LIBRARY_PATH=LIBDIR)
    if target == "exe":
        exe = os.path.join(workdir, f"{tag}.exe")
        rc, out, err = run([SLANGC, src, "-target", "exe", "-o", exe] + mode_args)
        if rc != 0:
            return None, err
        rc, out, err = run([exe], env=env)
        return out, err
    if target == "cppclang":
        # `-target cpp` (the shader-style prelude, which defines SLANG_INFINITY) built with the
        # system clang++; `-ffast-math` stands in for the downstream flags of `-fp-mode fast`.
        cpp = os.path.join(workdir, f"{tag}.cpp")
        exe = os.path.join(workdir, f"{tag}.cexe")
        rc, out, err = run([SLANGC, src, "-target", "cpp", "-o", cpp] + mode_args)
        if rc != 0:
            return None, err
        flags = ["-ffast-math"] if mode == "fast" else []
        rc, out, err = run(["clang++", "-std=c++17", "-w", "-include", "stdio.h",
                            "-I" + os.path.join(ROOT, "prelude"), "-I" + os.path.join(ROOT, "include"),
                            cpp, "-o", exe] + flags)
        if rc != 0:
            return None, err
        rc, out, err = run([exe])
        return out, err
    rc, out, err = run([SLANGI, src] + mode_args)
    if rc != 0 and not out:
        return None, err
    return out, err


def oracle(cases):
    inp = "\n".join(c.oracle_line() for c in cases) + "\n"
    p = subprocess.run([ORACLE], input=inp, capture_output=True, text=True)
    lines = p.stdout.splitlines()
    assert len(lines) == len(cases), (len(lines), len(cases))
    return {c.cid: l.strip() for c, l in zip(cases, lines)}


def ref_value(case, ref):
    """The reference as an integer comparable to the printed value, or None if target-defined."""
    if ref == "TD":
        return None
    if case.rkind in ("s", "h", "d"):
        return int(ref, 16)
    if case.rkind == "b":
        return int(ref)
    if case.rkind == "i":
        return int(ref)
    if case.rkind == "u":
        return int(ref)
    return None


def result_fmt(case):
    return case.rkind if case.rkind in ("s", "h", "d") else None


def classify(case, got, want):
    """'ok', or a mismatch class."""
    rf = result_fmt(case)
    if rf is None:
        if case.rkind == "i" and got >= 2**31:
            got -= 2**32
        return "ok" if got == want else "value"
    if is_nan(rf, got) and is_nan(rf, want):
        return "ok"
    if got == want:
        return "ok"
    if case.op in ("min", "max", "clamp"):
        gv, wv = exact_value(rf, got), exact_value(rf, want)
        if gv == wv == 0:
            return "zero-sign(min/max)"
        if is_nan(rf, got):
            return "nan-vs-number(min/max)"
    gv, wv = exact_value(rf, got), exact_value(rf, want)
    if gv == 0 and wv == 0:
        return "zero-sign"
    if gv == "nan" or wv == "nan":
        return "nan-vs-number"
    return "value"


# ---------------------------------------------------------------------------------------------
# Literal text pass

LIT_TARGETS = ["hlsl", "glsl", "cpp", "cuda", "metal", "wgsl", "spirv-asm"]
NUM = r"[-+]?(?:\d+\.\d*|\.\d+|\d+)(?:[eE][-+]?\d+)?"


def parse_c_literal(text, fmt):
    """Bits of `fmt` that a C-like literal expression denotes, or None if not a literal."""
    t = text.strip()
    # strip one level of type constructor and parentheses
    for _ in range(4):
        m = re.fullmatch(r"(?:half|__half|float16_t|float|double|f16|f32)?\((.*)\)", t)
        if m and t.count("(") == t.count(")"):
            t = m.group(1).strip()
        else:
            break
    t = t.replace(" ", "")
    if t in ("SLANG_INFINITY", "_slang_getInfinity(true)", "infh"):
        return round_special(fmt, "inf")
    if t in ("(-SLANG_INFINITY)", "-SLANG_INFINITY", "_slang_getInfinity(false)", "-infh"):
        return round_special(fmt, "-inf")
    if t in ("_slang_getNan()", "nanh", "-nanh"):
        return round_special(fmt, "nan")
    m = re.fullmatch(r"\(?(" + NUM + r")(?:f|h|L|l|HF|LF|lf)?/(" + NUM + r")(?:f|h|L|l|HF|LF|lf)?\)?", t)
    if m:
        a = fractions.Fraction(m.group(1))
        b = fractions.Fraction(m.group(2))
        if b == 0:
            if a == 0:
                return round_special(fmt, "nan")
            return round_special(fmt, "inf" if a > 0 else "-inf")
        return round_fraction(fmt, a / b)
    m = re.fullmatch(r"(" + NUM + r")(?:f|h|L|l|HF|LF|lf)?", t)
    if m:
        s = m.group(1)
        v = fractions.Fraction(s)
        return round_fraction(fmt, v, negzero=s.startswith("-"))
    return None


def round_special(fmt, kind):
    f = FMT[fmt]
    allones = ((1 << f["e"]) - 1) << f["m"]
    if kind == "nan":
        return allones | (1 << (f["m"] - 1))
    if kind == "inf":
        return allones
    return allones | (1 << (f["e"] + f["m"]))


def parse_spirv_literal(text, fmt):
    t = text.strip()
    if t.lower().startswith(("0x", "-0x")):
        neg = t.startswith("-")
        m = re.fullmatch(r"-?0x([01])\.?([0-9a-fA-F]*)p([-+]?\d+)", t)
        if not m:
            return None
        lead = int(m.group(1))
        fr = m.group(2) or "0"
        e = int(m.group(3))
        f = FMT[fmt]
        bias = (1 << (f["e"] - 1)) - 1
        if e == bias + 1:  # infinity or NaN
            fv = int(fr, 16)
            kind = "nan" if fv else ("-inf" if neg else "inf")
            if kind == "nan":
                return round_special(fmt, "nan") | ((1 << (f["e"] + f["m"])) if neg else 0)
            return round_special(fmt, kind)
        v = (lead + fractions.Fraction(int(fr, 16), 16 ** len(fr))) * fractions.Fraction(2) ** e
        return round_fraction(fmt, -v if neg else v, negzero=neg)
    try:
        v = fractions.Fraction(t)
    except ValueError:
        return None
    return round_fraction(fmt, v, negzero=t.startswith("-"))


def literal_pass(cases, folded, mode, workdir, keep):
    """Compile kernels storing folded results, parse the stored literals, compare bits.
    Metal and WGSL have no `double`, so they get a second kernel without the binary64 cases."""
    rep = literal_pass1(cases, folded, mode, workdir, ["hlsl", "glsl", "cpp", "cuda", "spirv-asm"], True)
    rep.update(literal_pass1(cases, folded, mode, workdir, ["metal", "wgsl"], False))
    return rep


def literal_pass1(cases, folded, mode, workdir, targets, with_double):
    sel = [c for c in cases if c.rkind in ("s", "h", "d") and "F" in c.variants
           and (c.cid, "F") in folded and c.op not in ("min", "max", "clamp", "abs", "fmodfn")
           and (with_double or (c.rkind != "d" and c.fmt != "d" and c.op != "toD"))]
    stores = []
    bufs = {"s": "outF", "h": "outH", "d": "outD"}
    for c in sel:
        stores.append((c, f"{bufs[c.rkind]}[{len(stores)}] = {case_expr(c, 'F')};"))
    src = ("RWStructuredBuffer<float> outF;\nRWStructuredBuffer<half> outH;\n"
           "RWStructuredBuffer<double> outD;\n[numthreads(1,1,1)]\nvoid main()\n{\n    "
           + "\n    ".join(s for _, s in stores) + "\n}\n")
    tagd = "d" if with_double else "nod"
    path = os.path.join(workdir, f"lit_{mode}_{tagd}.slang")
    with open(path, "w") as fh:
        fh.write(src)
    mode_args = [] if mode == "default" else ["-fp-mode", mode]
    report = {}
    for tgt in targets:
        extra = ["-capability", "spirv_1_5"] if tgt == "spirv-asm" else []
        outp = os.path.join(workdir, f"lit_{mode}_{tagd}.{tgt}")
        env = dict(os.environ, SLANG_RUN_SPIRV_VALIDATION="1")
        rc, out, err = run([SLANGC, path, "-target", tgt, "-stage", "compute", "-entry", "main",
                            "-o", outp] + mode_args + extra, env=env)
        if rc != 0:
            report[tgt] = dict(error=err[-2000:])
            continue
        text = open(outp).read()
        if tgt == "spirv-asm":
            got = spirv_store_literals(text)
        else:
            got = c_store_literals(text, tgt)
        report[tgt] = compare_literals(stores, got, folded, tgt)
    # Real downstream compilers.
    hl = os.path.join(workdir, f"lit_{mode}_{tagd}.hlsl")
    if "hlsl" in targets and os.path.exists(hl):
        report["dxc"] = dxc_check(hl, stores, folded, workdir)
    gl = os.path.join(workdir, f"lit_{mode}_{tagd}.glsl")
    if "glsl" in targets and os.path.exists(gl):
        report["glslang"] = glslang_check(gl, stores, folded, workdir)
    return report


def c_store_literals(text, tgt):
    """RHS texts of stores to outF/outH/outD, keyed by buffer and index."""
    res = {}
    pat = re.compile(r"(outF|outH|outD)_\d+\S*?(?:\[|\+)\s*(?:int\(|uint\(|i32\()?(\d+)L?\)?\]?\)?\)?\s*=\s*(.*);\s*$")
    for line in text.splitlines():
        m = pat.search(line)
        if m:
            res[(m.group(1), int(m.group(2)))] = m.group(3)
    return res


def spirv_store_literals(text):
    consts = {}
    types = {}
    for line in text.splitlines():
        m = re.match(r"\s*(%\S+)\s*=\s*OpTypeFloat\s+(\d+)", line)
        if m:
            types[m.group(1)] = int(m.group(2))
        m = re.match(r"\s*(%\S+)\s*=\s*OpConstant\s+(%\S+)\s+(\S+)", line)
        if m and m.group(2) in types:
            consts[m.group(1)] = m.group(3)
    chains = {}
    res = {}
    for line in text.splitlines():
        m = re.match(r"\s*(%\S+)\s*=\s*OpAccessChain\s+\S+\s+%(outF|outH|outD)\s+\S+\s+(%\S+)", line)
        if m:
            chains[m.group(1)] = (m.group(2), m.group(3))
        m = re.match(r"\s*OpStore\s+(%\S+)\s+(%\S+)", line)
        if m and m.group(1) in chains:
            buf, idx = chains[m.group(1)]
            res[(buf, idx)] = consts.get(m.group(2), None)
    # index ids like %int_5 -> 5
    out = {}
    for (buf, idx), lit in res.items():
        mi = re.match(r"%u?int_(\d+)", idx)
        if mi:
            out[(buf, int(mi.group(1)))] = lit if lit is not None else "<non-constant>"
    return out


def compare_literals(stores, got, folded, tgt):
    counts = Counter()
    bad = []
    bufname = {"s": "outF", "h": "outH", "d": "outD"}
    per_buf_index = defaultdict(int)
    for i, (c, _) in enumerate(stores):
        key = (bufname[c.rkind], i)
        txt = got.get(key)
        want = folded[(c.cid, "F")]
        if txt is None:
            counts["missing"] += 1
            continue
        if re.search(r"\b(nanh|infh)\b", txt):
            # WGSL has no `nanh` or `infh` token: the emitter printed the C++ spelling of a
            # binary16 NaN or infinity (slang-emit-wgsl.cpp:1212-1217).
            counts["invalid-token(nanh/infh)"] += 1
            if len(bad) < 8:
                bad.append(dict(case=c.oracle_line(), text=txt, folded=hex(want)))
            continue
        if tgt == "spirv-asm":
            bits = parse_spirv_literal(txt, c.rkind) if txt != "<non-constant>" else None
        else:
            bits = parse_c_literal(txt, c.rkind)
        if bits is None:
            counts["not-a-literal"] += 1
            if len(bad) < 8:
                bad.append(dict(case=c.oracle_line(), text=txt, folded=hex(want)))
            continue
        if bits == want or (is_nan(c.rkind, bits) and is_nan(c.rkind, want)):
            if is_nan(c.rkind, want) and (bits >> (FMT[c.rkind]["w"] - 1)) != (want >> (FMT[c.rkind]["w"] - 1)):
                counts["nan-sign-lost"] += 1
            else:
                counts["ok"] += 1
        else:
            counts["mismatch"] += 1
            if len(bad) < 8:
                bad.append(dict(case=c.oracle_line(), text=txt, read=hex(bits), folded=hex(want)))
    return dict(counts=dict(counts), examples=bad)


def dxc_check(hlsl_path, stores, folded, workdir):
    out = os.path.join(workdir, "lit.dxil.txt")
    rc, so, se = run(["dxc", "-T", "cs_6_2", "-E", "main", "-enable-16bit-types", "-Fc", out, hlsl_path])
    if rc != 0:
        return dict(error=se[-1500:])
    text = open(out).read()
    vals = []
    for line in text.splitlines():
        m = re.search(r"@dx\.op\.rawBufferStore\.(f16|f32|f64)\(.*?, (?:half|float|double) ([^,]+),", line)
        if m:
            vals.append((m.group(1), m.group(2).strip()))
    counts = Counter()
    bad = []
    nd = [st for st in stores if st[0].rkind != "d"]
    if len(vals) != len(nd):
        return dict(error=f"store count {len(vals)} != {len(nd)}")
    for (c, _), (ty, txt) in zip(nd, vals):
        want = folded[(c.cid, "F")]
        bits = llvm_const_bits(txt, c.rkind)
        if bits is None:
            counts["not-a-literal"] += 1
            if len(bad) < 8:
                bad.append(dict(case=c.oracle_line(), text=txt))
        elif bits == want or (is_nan(c.rkind, bits) and is_nan(c.rkind, want)):
            counts["ok"] += 1
        else:
            counts["mismatch"] += 1
            if len(bad) < 8:
                bad.append(dict(case=c.oracle_line(), text=txt, read=hex(bits), folded=hex(want)))
    return dict(counts=dict(counts), examples=bad)


def llvm_const_bits(txt, fmt):
    """LLVM IR float constant text -> bits of fmt. LLVM prints `float`/`double` as a decimal
    when exact, else as the 16-digit hex of the double; `half` as 0xH followed by 4 digits."""
    t = txt.strip()
    if t.startswith("0xH"):
        return int(t[3:], 16)
    if t.startswith("0x"):
        d = struct.unpack("<d", struct.pack("<Q", int(t[2:], 16)))[0]
    else:
        try:
            d = float(t)
        except ValueError:
            return None
    if fmt == "d":
        return struct.unpack("<Q", struct.pack("<d", d))[0]
    if math.isnan(d):
        return round_special(fmt, "nan")
    if math.isinf(d):
        return round_special(fmt, "inf" if d > 0 else "-inf")
    return round_fraction(fmt, fractions.Fraction(d), negzero=math.copysign(1.0, d) < 0)


def glslang_check(glsl_path, stores, folded, workdir):
    spv = os.path.join(workdir, "lit.glsl.spv")
    comp = glsl_path + ".comp"
    with open(comp, "w") as fh:
        fh.write(open(glsl_path).read())
    rc, so, se = run(["glslangValidator", "-V", "--target-env", "vulkan1.2", "-o", spv, comp])
    if rc != 0:
        return dict(error=(so + se)[-1500:])
    rc, dis, se = run(["spirv-dis", spv])
    if rc != 0:
        return dict(error=se[-800:])
    got = spirv_store_literals_glsl(dis)
    counts = Counter()
    bad = []
    if len(got) != len(stores):
        return dict(error=f"store count {len(got)} != {len(stores)}")
    for (c, _), txt in zip(stores, got):
        want = folded[(c.cid, "F")]
        bits = parse_spirv_literal(txt, c.rkind) if txt else None
        if bits is None:
            counts["not-a-literal"] += 1
            if len(bad) < 8:
                bad.append(dict(case=c.oracle_line(), text=txt))
        elif bits == want or (is_nan(c.rkind, bits) and is_nan(c.rkind, want)):
            counts["ok"] += 1
        else:
            counts["mismatch"] += 1
            if len(bad) < 8:
                bad.append(dict(case=c.oracle_line(), text=txt, read=hex(bits), folded=hex(want)))
    return dict(counts=dict(counts), examples=bad)


def spirv_store_literals_glsl(dis):
    consts = {}
    for line in dis.splitlines():
        m = re.match(r"\s*(%\S+)\s*=\s*OpConstant\s+%\S+\s+(\S+)", line)
        if m:
            consts[m.group(1)] = m.group(2)
    vals = []
    for line in dis.splitlines():
        m = re.match(r"\s*OpStore\s+%\S+\s+(%\S+)", line)
        if m:
            vals.append(consts.get(m.group(1)))
    return vals


# ---------------------------------------------------------------------------------------------


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--quick", action="store_true")
    ap.add_argument("--modes", default="precise,fast,default")
    ap.add_argument("--json")
    ap.add_argument("--keep")
    ap.add_argument("--chunk", type=int, default=400)
    args = ap.parse_args()

    cases = build_cases(args.quick)
    by_id = {c.cid: c for c in cases}
    ref = oracle(cases)
    workdir = args.keep or tempfile.mkdtemp(prefix="float_diff_")
    os.makedirs(workdir, exist_ok=True)

    summary = {}
    for mode in args.modes.split(","):
        results = {"exe": {}, "cppclang": {}, "slangi": {}}
        errors = []
        for tgt in ("exe", "cppclang", "slangi"):
            for k in range(0, len(cases), args.chunk):
                chunk = cases[k:k + args.chunk]
                out, err = run_chunk(chunk, tgt, mode, workdir, f"{tgt}_{mode}_{k}")
                if out is None:
                    first = next((l for l in err.splitlines() if "error" in l), err[:300])
                    errors.append(dict(target=tgt, chunk=k, err=first[:400]))
                    continue
                results[tgt].update(parse_output(out, by_id))
        stats = defaultdict(Counter)
        by_op = defaultdict(Counter)
        examples = defaultdict(list)
        for c in cases:
            want = ref_value(c, ref[c.cid])
            for tgt in ("exe", "cppclang", "slangi"):
                for v in c.variants:
                    got = results[tgt].get((c.cid, v))
                    key = f"{tgt}/{v}"
                    if got is None:
                        stats[key]["not-run"] += 1
                        continue
                    if want is None:
                        stats[key]["target-defined"] += 1
                        continue
                    cls = classify(c, got, want)
                    stats[key][cls] += 1
                    if cls != "ok":
                        by_op[key][f"{c.fmt}.{c.op}:{cls}"] += 1
                    if cls != "ok":
                        ex = examples[(key, c.op, cls)]
                        if len(ex) < 3:
                            ex.append(dict(case=c.oracle_line(), expr=case_expr(c, v), got=got,
                                           want=want, ref=ref[c.cid]))
            # folded vs run time on the same target
            for tgt in ("exe", "cppclang", "slangi"):
                f, r = results[tgt].get((c.cid, "F")), results[tgt].get((c.cid, "R"))
                if f is not None and r is not None and want is None and f != r:
                    stats[f"{tgt}/F-vs-R(target-defined)"]["differ"] += 1
                    ex = examples[(f"{tgt}/F-vs-R", c.op, "target-defined")]
                    if len(ex) < 3:
                        ex.append(dict(case=c.oracle_line(), F=f, R=r))
        folded = dict(results["cppclang"])
        folded.update(results["exe"])
        lit = literal_pass(cases, folded, mode, workdir, args.keep)
        chunks = Counter()
        for e in errors:
            chunks[e["target"] + " failed"] += 1
        nchunks = (len(cases) + args.chunk - 1) // args.chunk
        summary[mode] = dict(
            chunks=dict(total_per_target=nchunks, **chunks),
            by_op={k: dict(v) for k, v in by_op.items()},
            stats={k: dict(v) for k, v in stats.items()},
            examples={f"{k[0]} {k[1]} {k[2]}": v for k, v in examples.items()},
            errors=errors, literals=lit)

    print(f"cases: {len(cases)}  workdir: {workdir}")
    for mode, s in summary.items():
        print(f"\n=== -fp-mode {mode}")
        for k in sorted(s["stats"]):
            print(f"  {k:32s} {dict(sorted(s['stats'][k].items()))}")
        print(f"  chunks: {s['chunks']}")
        errs = Counter((e["target"], re.sub(r"\S*\.slang\(\d+\)", "<file>", e["err"])[:160]) for e in s["errors"])
        for (t, msg), n in errs.items():
            print(f"  ERROR x{n} {t}: {msg}")
        print("  mismatches by op:")
        for k in sorted(s["by_op"]):
            print(f"    {k:14s} {dict(sorted(s['by_op'][k].items()))}")
        print("  mismatch examples:")
        for k, v in sorted(s["examples"].items()):
            print(f"    {k}: {v[0]}")
        print("  literal text:")
        for t, r in s["literals"].items():
            print(f"    {t:10s} {r.get('counts', r.get('error', '')[:200])}")
            for ex in r.get("examples", [])[:3]:
                print(f"        {ex}")
    if args.json:
        with open(args.json, "w") as fh:
            json.dump(summary, fh, indent=1, default=str)


if __name__ == "__main__":
    main()

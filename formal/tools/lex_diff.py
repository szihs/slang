#!/usr/bin/env python3
"""Differential harness for Slang's lexical structure: literals and the preprocessor.

Three parts:

1. Numeric literals. Each spelling is compiled by slangc inside
       struct S {}; void main() { S s = <LIT>; }
   which forces a type-mismatch error (E30019) that names the literal's type.
   Any other error means the literal was rejected; warnings are recorded by code.
   Accepted literals are then run through slangi, which prints the value bits
   (integers as uint64_t, floats via bit_cast). Observations are compared with the
   spec model and the implementation model from the Lean oracle (lex-oracle).

2. Character literals, the same way (value printed with %u).

3. The preprocessor: each case is run through `slangc -E` and `clang -E -P -x c`;
   outputs are compared as token sequences. `#if` cases are also compared with the
   Lean `#if` models (PP.Impl, PP.C).

Usage: python3 -I formal/tools/lex_diff.py [--quick] [--json OUT]
"""
import concurrent.futures as cf
import itertools
import json
import os
import random
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SLANGC = os.path.join(ROOT, "build/Debug/bin/slangc")
SLANGI = os.path.join(ROOT, "build/Debug/bin/slangi")
ORACLE = os.path.join(ROOT, "formal/.lake/build/bin/lex-oracle")
CLANG = "clang"
WORK = tempfile.mkdtemp(prefix="lexdiff-")

DIAG_RE = re.compile(r"^(error|warning)\[E(\d+)\]|^\S+\(\d+\): (error|warning) (\d+):", re.M)
TYPE_RE = re.compile(r"expected an expression of type 'S', got '([^']+)'")

INT_TYPES = {"int", "uint", "int64_t", "uint64_t", "intptr_t", "uintptr_t"}
FLOAT_FMT = {"half": ("(uint)bit_cast<uint16_t>", "%u", 15), "float": ("bit_cast<uint>", "%u", 31),
             "double": ("bit_cast<uint64_t>", "%llu", 63)}


def run(cmd, inp=None, timeout=60):
    p = subprocess.run(cmd, input=inp, capture_output=True, text=True, timeout=timeout)
    return p.returncode, p.stdout, p.stderr


class Oracle:
    def __init__(self):
        self.p = subprocess.Popen([ORACLE], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def ask(self, line):
        self.p.stdin.write(line + "\n")
        self.p.stdin.flush()
        return json.loads(self.p.stdout.readline())


def write(name, text):
    path = os.path.join(WORK, name)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    return path


def diags_of(text):
    out = []
    for m in DIAG_RE.finditer(text):
        sev = m.group(1) or m.group(3)
        code = int(m.group(2) or m.group(4))
        out.append((sev, code))
    return out


# ---------------------------------------------------------------------------
# Literals


def observe_literal(idx, lit, neg):
    expr = ("-" if neg else "") + lit
    src = write(f"l{idx}.slang", "struct S {};\nvoid main()\n{\n    S s = %s;\n}\n" % expr)
    _, out, err = run([SLANGC, src, "-target", "spirv-asm", "-stage", "compute", "-entry", "main",
                       "-o", os.devnull])
    text = out + err
    ds = diags_of(text)
    m = TYPE_RE.search(text)
    ty = m.group(1) if m else None
    errors = [c for s, c in ds if s == "error" and c != 30019]
    warnings = sorted({c for s, c in ds if s == "warning"})
    obs = {"accepted": ty is not None and not errors, "ty": ty, "errors": errors,
           "warnings": warnings, "bits": None}
    if obs["accepted"]:
        if ty in INT_TYPES:
            body = 'printf("%%llu\\n", (uint64_t)(%s));' % expr
            mask = None
        elif ty in FLOAT_FMT:
            fn, fmt, sign = FLOAT_FMT[ty]
            body = 'printf("%s\\n", %s(%s));' % (fmt, fn, expr)
            mask = (1 << sign) - 1
        else:
            body = None
        if body:
            prog = write(f"v{idx}.slang", "void main()\n{\n    %s\n}\n" % body)
            rc, vout, verr = run([SLANGI, prog])
            try:
                v = int(vout.strip().splitlines()[0])
                obs["bits"] = v & mask if mask else v
            except (ValueError, IndexError):
                obs["bits"] = "slangi-failed: " + (vout + verr).strip()[:200]
    return obs


def compare_literal(obs, model):
    spec, impl = model["spec"], model["impl"]
    # implementation model
    i_ok = impl["accepted"] == obs["accepted"]
    if i_ok and obs["accepted"]:
        i_ok = impl["ty"] == obs["ty"] and impl["bits"] == obs["bits"]
        iw = sorted({d for d in impl["diags"] if d not in (10003, 10012, 39999)})
        i_ok = i_ok and iw == obs["warnings"]
    # spec model
    if spec is None:
        s_ok = not obs["accepted"]
    else:
        s_ok = obs["accepted"] and spec["ty"] == obs["ty"] and spec["bits"] == obs["bits"]
        if s_ok:
            # the spec requires a warning exactly on its (*) rows and rules 1, 2, 4;
            # the octal warning (10002) is also required by expressions-literal.md:60
            s_ok = spec["warn"] == bool([w for w in obs["warnings"] if w != 10002])
    return i_ok, s_ok


CURATED = [
    # from the task brief
    "0x", "1e", "1.", ".5", "0b102", "08", "0xFFFFFFFF", "2147483648", "9223372036854775808",
    "18446744073709551615", "18446744073709551616", "1e400f", "0x1.8p1", "0x1p-149f",
    # suffixes
    "1u", "1U", "1l", "1L", "1ll", "1LL", "1lL", "1Ll", "1ul", "1uL", "1Ul", "1UL", "1lu", "1LU",
    "1ull", "1ULL", "1llu", "1LLU", "1uu", "1lul", "1z", "1Z", "1uz", "1zu", "1lz", "1zl", "1zz",
    "123f", "123h", "123.f", "123e0f", "1.0hF", "1.0Hf", "1.0hf", "1.0fh", "1.0lf", "1.0LF", "1.0fl",
    "1.0Lf", "1.0ll", "1.0u",
    # bases and digits
    "0", "00", "01", "07", "010", "0377", "09", "0b", "0B", "0X", "0x0", "0X1F", "0b1", "0B10",
    "0b12", "0xG", "0xu", "0xl", "0xll", "0bu", "0x_", "0_", "1_000", "1__0", "0x_FF", "0b_1",
    "1_000u", "0x8000_0000", "4294967295", "4294967296", "4294967295u", "4294967296u",
    "0xFFFFFFFFFFFFFFFF", "0x10000000000000000", "0x7FFFFFFF", "0x80000000", "0x7FFFFFFFFFFFFFFF",
    "0x8000000000000000", "9223372036854775807", "9223372036854775808LL", "9223372036854775808u",
    "18446744073709551615u", "18446744073709551616u", "5000000000U", "0x10494810000UZ",
    "9223372036854775808z", "18446744073709551615z", "0xFFFFFFFFFFFFFFFFz", "2147483648L",
    # floats
    "123.0", "123.", "123e3", "123e+3", "123e-3", "1.23e2", "0x123p4", "0xC8p-4", "0xC.8p0",
    "123.0lf", "123.0hf", "1#INFhf", "1#INFf", "1#INFlf", "1#INF", "0#INF", ".5#INF", "1.#INF",
    "0x1#INF", "0x#INF", "0x.#INF", "1#IN", "1#INFx", "0e0", "0e5", "0E5", "0e+1", "0e-3", "00e0",
    "01e1", "0123e5", "09.5", "08.", "00.8", "01.5", "01.8", "07.5e1", "0.5", "0.", ".0", "1e+",
    "1e-", "1.5e", "1e5e5", "1.e5", "1.E5", "1.e", "0x1.8", "0x1.", "0x.8", "0x.", "0x.p1",
    "0x1p", "0x1p+", "0x1P3", "0X1p3", "0x1p3l", "0x1p3h", "0x1.fffffep127f", "0x1.ffffffp127f",
    "0x1p128f", "0x1p-150f", "0x1p-126f", "0x1.000001p0f", "0x1.0000000000001p0", "0x1p1023l",
    "0x1p1024l", "0x1p-1074l", "0x1p-1075l", "0x1p15h", "0x1p16h", "0x1p-24h", "0x1p-25h",
    "0x1.ffcp15h", "0x1.ffep15h", "65504.0h", "65519.0h", "65520.0h", "6e-8h", "5.96e-8h", "2e-8h",
    "3.4028234e38f", "3.4028235e38f", "3.4028236e38f", "1e39", "1e-45f", "7e-46f", "1e-46f",
    "1.7976931348623157e308l", "1.7976931348623159e308l", "1e309l", "4.9e-324l", "2e-324l",
    "1e400", "1e-400", "1e99999999999999999999", "1e-99999999999999999999",
    "0x1p99999999999999999999", "0x1p-99999999999999999999", "0x0p99999", "0.0e99999",
    "1.000488281250000000867361737988403547205962240695953369140625h",
    "0.1h", "0.1f", "0.1l", "0.1", "0.3h", "1.1h", "100.1h", "3.14159h",
    "0x1.8p1_", "1.5_", "1_.5",
]

NEG = ["2147483648", "2147483648L", "2147483648LL", "2147483648u", "9223372036854775808",
       "9223372036854775808L", "9223372036854775808LL", "9223372036854775808z",
       "9223372036854775808u", "18446744073709551615", "0x80000000", "0x8000000000000000",
       "2147483647", "0", "1", "1u", "1.5", "1e400f"]


def enumerate_spellings(alpha, n):
    out = []
    for k in range(1, n + 1):
        for t in itertools.product(alpha, repeat=k):
            s = "".join(t)
            if s[0].isdigit() or (s[0] == "." and len(s) > 1 and s[1].isdigit()):
                out.append(s)
    return out


def random_spellings(rng, count):
    out = []
    for _ in range(count):
        kind = rng.randrange(4)
        if kind == 0:   # decimal float with random digits and exponent
            a = "".join(rng.choice("0123456789") for _ in range(rng.randrange(1, 25)))
            b = "".join(rng.choice("0123456789") for _ in range(rng.randrange(0, 25)))
            e = rng.randrange(-330, 330)
            sfx = rng.choice(["", "f", "h", "l", "lf", "hf"])
            a = a.lstrip("0") or "0"
            out.append(f"{a}.{b}e{e}{sfx}")
        elif kind == 1:  # hex float
            a = "".join(rng.choice("0123456789abcdef") for _ in range(rng.randrange(1, 20)))
            b = "".join(rng.choice("0123456789abcdef") for _ in range(rng.randrange(0, 20)))
            e = rng.randrange(-1100, 1100)
            sfx = rng.choice(["", "f", "h", "l"])
            out.append(f"0x{a}.{b}p{e}{sfx}")
        elif kind == 2:  # integer near a boundary
            v = rng.choice([2**31, 2**32, 2**63, 2**64]) + rng.randrange(-3, 3)
            if v < 0:
                v = 0
            base = rng.choice(["dec", "hex", "bin", "oct"])
            body = {"dec": str(v), "hex": hex(v), "bin": bin(v), "oct": "0" + oct(v)[2:]}[base]
            out.append(body + rng.choice(["", "u", "l", "ll", "ul", "ull", "z", "uz", "LL", "U"]))
        else:  # half-precision decimal near a rounding boundary
            m = rng.randrange(1024, 2048)
            e = rng.randrange(-24, 5)
            # exact midpoint between two halves, nudged a tiny amount either way
            from fractions import Fraction as F
            mid = (F(2 * m + 1, 2) * F(2) ** e)
            nudge = F(rng.choice([-1, 1]), 2 ** rng.randrange(40, 70))
            x = mid * (1 + nudge) if rng.random() < 0.8 else mid
            out.append(frac_to_decimal(x) + "h")
    return out


def frac_to_decimal(x):
    # exact decimal expansion of a dyadic rational
    from fractions import Fraction as F
    n, d = x.numerator, x.denominator
    k = 0
    while d % 2 == 0:
        d //= 2
        k += 1
    assert d == 1
    digits = str(n * 5 ** k)
    if k == 0:
        return digits + ".0"
    digits = digits.rjust(k + 1, "0")
    return digits[:-k] + "." + digits[-k:]


def literal_part(oracle, quick, report):
    spellings = list(dict.fromkeys(CURATED))
    alpha = list("018xb.eulpf_z")
    spellings += [s for s in enumerate_spellings(alpha, 2 if quick else 3) if s not in spellings]
    rng = random.Random(1234)
    spellings += random_spellings(rng, 60 if quick else 400)
    cases = [(s, False) for s in spellings] + [(s, True) for s in NEG]
    models = [oracle.ask(f"lit {1 if neg else 0} {s}") for s, neg in cases]
    with cf.ThreadPoolExecutor(max_workers=8) as ex:
        obs = list(ex.map(lambda a: observe_literal(*a), [(i, s, n) for i, (s, n) in enumerate(cases)]))
    tot = {"cases": len(cases), "impl_agree": 0, "spec_agree": 0, "accepted": 0}
    diffs = []
    for (s, neg), m, o in zip(cases, models, obs):
        i_ok, s_ok = compare_literal(o, m)
        tot["impl_agree"] += i_ok
        tot["spec_agree"] += s_ok
        tot["accepted"] += o["accepted"]
        if not (i_ok and s_ok):
            diffs.append({"spelling": ("-" if neg else "") + s, "observed": o, "model": m,
                          "impl_model_agrees": i_ok, "spec_model_agrees": s_ok})
    report["literals"] = {"totals": tot, "disagreements": diffs}
    print(f"[literals] {tot}")
    for d in diffs:
        tag = ("I" if not d["impl_model_agrees"] else "-") + ("S" if not d["spec_model_agrees"] else "-")
        o = d["observed"]
        print(f"  {tag} {d['spelling']!r}: observed acc={o['accepted']} ty={o['ty']} bits={o['bits']} "
              f"err={o['errors']} warn={o['warnings']} | spec={d['model']['spec']} | impl={d['model']['impl']}")


# ---------------------------------------------------------------------------
# Character literals

CHARS = ["'A'", "'\\0'", "'\\t'", "'\\x53'", "'\"'", "'\\''", "'\\\\'", "'\\110'", "'\\x{75bcd15}'",
         "'\\u{75bcd15}'", "'\\u0041'", "'\\U0001F60A'", "'\\q'", "''", "'ab'", "'\\x'", "'\\x{}'",
         "'\\u12'", "'\\377'", "'\\400'", "'\\777'", "'\\x100'", "'\\xFFFFFFFF'", "'\\x100000000'",
         "'\\x0000000041'", "'\\u{110000}'", "'\\uD800'", "'\\8'", "'\\1234'", "'\\a'", "'\\?'",
         "'\u00e9'", "'\U0001F60A'"]


def observe_char(idx, lit):
    src = write(f"c{idx}.slang", "struct S {};\nvoid main()\n{\n    S s = %s;\n}\n" % lit)
    _, out, err = run([SLANGC, src, "-target", "spirv-asm", "-stage", "compute", "-entry", "main",
                       "-o", os.devnull])
    text = out + err
    ds = diags_of(text)
    m = TYPE_RE.search(text)
    errors = [c for s, c in ds if s == "error" and c != 30019]
    obs = {"accepted": m is not None and not errors, "ty": m.group(1) if m else None,
           "errors": errors, "value": None}
    if obs["accepted"]:
        prog = write(f"cv{idx}.slang", "void main()\n{\n    uint v = %s;\n    printf(\"%%u\\n\", v);\n}\n" % lit)
        _, vout, _ = run([SLANGI, prog])
        try:
            obs["value"] = int(vout.strip().splitlines()[0])
        except (ValueError, IndexError):
            obs["value"] = "slangi-failed"
    return obs


def char_part(oracle, report):
    models = [oracle.ask("chr " + c) for c in CHARS]
    with cf.ThreadPoolExecutor(max_workers=8) as ex:
        obs = list(ex.map(lambda a: observe_char(*a), list(enumerate(CHARS))))
    tot = {"cases": len(CHARS), "impl_agree": 0, "spec_agree": 0}
    diffs = []
    for c, m, o in zip(CHARS, models, obs):
        val = o["value"] if o["accepted"] else None
        i_ok = m["impl"] == val
        s_ok = m["spec"] == val and (val is None or o["ty"] == "uint")
        tot["impl_agree"] += i_ok
        tot["spec_agree"] += s_ok
        if not (i_ok and s_ok):
            diffs.append({"literal": c, "observed": o, "model": m})
    report["chars"] = {"totals": tot, "disagreements": diffs}
    print(f"[chars] {tot}")
    for d in diffs:
        print(f"  {d['literal']}: observed={d['observed']} model={d['model']}")


# ---------------------------------------------------------------------------
# Preprocessor

TOKEN_RE = re.compile(r'"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|[A-Za-z_]\w*|\d[\w.]*|##|<<|>>|<=|>=|==|!=|&&|\|\||\S')


def toks(text):
    return TOKEN_RE.findall(text)


def slang_pp(src):
    rc, out, err = run([SLANGC, "-E", src])
    ds = diags_of(out + err)
    # slangc prints diagnostics on stderr, the token stream on stdout
    return out, [c for s, c in ds if s == "error"], [c for s, c in ds if s == "warning"]


def clang_pp(src):
    rc, out, err = run([CLANG, "-E", "-P", "-x", "c", src])
    errs = re.findall(r": (?:fatal )?error: (.*)", err)
    return out, errs


IF_EXPRS = [
    "1 | 1 ^ 1", "1 ^ 1 | 1", "2 & 3 ^ 1", "1 ? 2 : 0", "0 ? 1 : 0", "0 && ( 1 / 0 )",
    "1 || ( 1 / 0 )", "0 && ( 1 % 0 )", "1 / 0", "0X10 == 16", "0x10 == 16", "010 == 8",
    "010 == 10", "0b11 == 3", "0x100000000", "4294967296 == 0", "2147483647 + 1 > 0",
    "- 1 > 0u", "1u - 2 > 0", "+ 1", "( 1 << 32 ) == 1", "( 1 << 31 ) < 0", "- 2147483647 - 1 < 0",
    "1 + 2 * 3 == 7", "2 - 1 - 1", "( 1 | 2 ) == 3", "1 & 2 | 4", "6 & 3 ^ 1", "! 0", "~ 0 == - 1",
    "UNDEFINED_X == 0", "1 == 1 == 1", "3 > 2 > 1", "10 % 3 == 1", "- 7 / 2 == - 3", "- 7 % 2 == - 1",
    "1 < 2 && 2 < 3", "0 || 0 || 1", "( 1 )", "( ( 2 ) * ( 3 ) ) == 6", "1L == 1", "100000000000 > 0",
]

MACRO_CASES = {
    "stringize": '#define STR(x) #x\n#define XSTR(x) STR(x)\n#define ONE 1\nSTR(ONE) XSTR(ONE)\nSTR( a  +   b ) STR("q\\n") STR(\'"\')\n',
    "paste": "#define CAT(a,b) a##b\n#define ONE 1\nCAT(O,NE) CAT(1,2) CAT(x,) CAT(,y) CAT(+,=)\n",
    "paste_then_expand": "#define CAT(a,b) a##b\n#define AB done\nCAT(A,B)\n",
    "no_preexpand_for_paste": "#define CAT(a,b) a##b\n#define X 1\nCAT(X,X)\n",
    "variadic": "#define F(...) f(__VA_ARGS__)\n#define G(a,...) g(a, __VA_ARGS__)\nF() F(1) F(1,2,3) G(1,2) G(1)\n",
    "va_opt_comma": "#define H(fmt, ...) h(fmt, ##__VA_ARGS__)\nH(1) H(1,2)\n",
    "self_ref": "#define A A + 1\n#define B C\n#define C B\nA B C\n",
    "indirect_recursion": "#define f(x) x g\n#define g f\nf(1)(2)(3)\n",
    "fn_name_alone": "#define F(x) [x]\nF F (1) F\n(2)\n",
    "arg_preexpansion": "#define ID(x) x\n#define TWO 2\n#define P(x) ID(x) #x\nP(TWO)\n",
    "nested_args": "#define ID(x) x\nID(ID(ID(3))) ID((1,2)) ID([1,2])\n",
    "empty_arg": "#define E(x) <x>\nE() E( )\n",
    "object_parens": "#define O (1)\n#define P() 2\nO P() P\n",
    "redefine_same": "#define X 1\n#define X 1\nX\n",
    "undef": "#define X 1\n#undef X\nX\n",
    "line_cont": "#define LONG 1 + \\\n 2\nLONG\n",
    "comment_in_directive": "#define X /* c */ 1 // tail\nX\n#if /* c */ 1 // tail\nyes\n#endif\n",
    "elif_after_taken": "#if 1\na\n#elif 1/0\nb\n#else\nc\n#endif\n",
    "elif_chain": "#if 0\na\n#elif 0\nb\n#elif 1\nc\n#else\nd\n#endif\n",
    "else_else": "#if 1\na\n#else\nb\n#else\nc\n#endif\n",
    "skipped_garbage": "#if 0\n#garbage directive\n#if 1/0\n#endif\n#endif\nok\n",
    "defined_forms": "#define X\n#if defined X && defined(X) && !defined(Y)\nyes\n#endif\n",
    "defined_from_macro": "#define D defined(X)\n#define X\n#if D\nyes\n#else\nno\n#endif\n",
    "ifdef_fnmacro": "#define F(x) x\n#ifdef F\nyes\n#endif\n#if F\nz\n#endif\n",
    "line_macro": "a __LINE__\n#line 100\nb __LINE__\nc __LINE__\n",
    "line_file": '#line 7 "foo.slang"\n__LINE__ __FILE__\n',
    "line_in_macro_args": "#define L(x) x __LINE__\nL(\n1\n)\n",
    "counter_like": "#define X __LINE__\nX\nX\n",
    "hash_in_obj": "#define H # x\nH\n",
    "hashhash_leading": "#define B(x) x ## ## x\nB(1)\n",
    "string_concat_tokens": '#define S(x) #x\nS(\\n) S("\\"") S(a\\b)\n',
    "pragma_once_include": None,  # built below
    "include_twice": None,
    "macro_spanning_lines": "#define F(a,b) a+b\nF(1,\n2)\n",
    "unterminated_args": "#define F(a) a\nF(1\n",
    "too_many_args": "#define F(a) a\nF(1,2)\n",
    "too_few_args": "#define F(a,b) a b\nF(1)\n",
    "if_trailing": "#if 1 2\nx\n#endif\n",
    "error_directive": "#if 0\n#error not reached\n#endif\nok\n",
    "warning_directive": "#warning hello\nok\n",
    "null_directive": "#\nok\n",
    "unknown_directive": "#foo\nok\n",
    "ifndef_guard": "#ifndef G\n#define G\nfirst\n#endif\n#ifndef G\nsecond\n#endif\n",
    "macro_param_named_define": "#define F(defined) defined\nF(1)\n",
    "define_defined": "#define defined 1\n",
    "va_args_outside": "__VA_ARGS__\n",
    "paste_invalid": "#define C(a,b) a##b\nC(+,-) C(.,.)\n",
    "cr_only_lines": "a __LINE__\rb __LINE__\rc __LINE__\n",
    "crlf_lines": "a __LINE__\r\nb __LINE__\r\nc __LINE__\r\n",
    "backslash_space_newline": "#define X 1 \\ \n2\nX\n",
    "comment_line_cont": "// comment \\\nhidden\nshown\n",
    "block_comment_in_macro_call": "#define F(a) [a]\nF(/* x */ 1 /* y */)\n",
    "if_fnmacro_name_crosses_line": "#define F(x) x\n#if !F\nz\n#endif\nafter\n",
    "hashhash_first": "#define P(x) ## x\nP(1)\n",
    "hashhash_last": "#define Q(x) x ##\nQ(1)\n",
    "hashhash_double": "#define B(x) x ## ## x\nB(1)\n",
    "if_empty": "#if\nx\n#endif\n",
    "elif_after_else": "#if 0\na\n#else\nb\n#elif 1\nc\n#endif\n",
    "include_missing": '#include "no_such_file_xyz.h"\nok\n',
    "stray_backslash_arg": "#define S(x) #x\nS(\\)\n",
    "unterminated_block_comment": "a /* never closed\n",
    "nested_block_comment": "a /* x /* y */ b */ c\n",
}


def build_include_cases():
    inc = write("inc_once.h", "#pragma once\nonce_body\n")
    inc2 = write("inc_plain.h", "plain_body\n")
    MACRO_CASES["pragma_once_include"] = f'#include "{inc}"\n#include "{inc}"\nend\n'
    MACRO_CASES["include_twice"] = f'#include "{inc2}"\n#include "{inc2}"\nend\n'


def pp_part(oracle, report):
    build_include_cases()
    if_res = []
    for i, e in enumerate(IF_EXPRS):
        src = write(f"if{i}.slang", f"#if {e}\nyes\n#else\nno\n#endif\n")
        sout, serr, swarn = slang_pp(src)
        cout, cerr = clang_pp(src)
        st, ct = toks(sout), toks(cout)
        s_val = "yes" in st
        c_val = None if cerr else ("yes" in ct)
        model = oracle.ask("pp " + e)
        m_ok = (model["impl"]["value"] == s_val and model["impl"]["error"] == bool(serr))
        c_ok = (model["c"] == c_val)
        if_res.append({"expr": e, "slang": {"yes": s_val, "errors": serr, "warnings": swarn},
                       "clang": {"yes": c_val, "errors": cerr}, "model": model,
                       "impl_model_agrees": m_ok, "c_model_agrees": c_ok,
                       "slang_vs_clang_agree": (not serr and c_val is not None and s_val == c_val)
                       or (bool(serr) and c_val is None)})
    mac_res = []
    for name, text in MACRO_CASES.items():
        src = write(f"m_{name}.slang", text)
        sout, serr, swarn = slang_pp(src)
        cout, cerr = clang_pp(src)
        st, ct = toks(sout), toks(cout)
        mac_res.append({"case": name, "slang_tokens": st, "clang_tokens": ct, "slang_errors": serr,
                        "slang_warnings": swarn, "clang_errors": cerr,
                        "same_tokens": st == ct, "same_error_status": bool(serr) == bool(cerr)})
    report["pp_if"] = if_res
    report["pp_macros"] = mac_res
    n_if = len(if_res)
    print(f"[pp #if] cases={n_if} impl_model_agree={sum(r['impl_model_agrees'] for r in if_res)} "
          f"c_model_agree={sum(r['c_model_agrees'] for r in if_res)} "
          f"slang_eq_clang={sum(r['slang_vs_clang_agree'] for r in if_res)}")
    for r in if_res:
        if not (r["impl_model_agrees"] and r["c_model_agrees"] and r["slang_vs_clang_agree"]):
            print(f"  #if {r['expr']}: slang={r['slang']} clang={r['clang']} model={r['model']}")
    print(f"[pp macros] cases={len(mac_res)} same_tokens={sum(r['same_tokens'] for r in mac_res)} "
          f"same_error_status={sum(r['same_error_status'] for r in mac_res)}")
    for r in mac_res:
        if not (r["same_tokens"] and r["same_error_status"]):
            print(f"  {r['case']}: slang={' '.join(r['slang_tokens'])!r} err={r['slang_errors']} "
                  f"warn={r['slang_warnings']} | clang={' '.join(r['clang_tokens'])!r} err={r['clang_errors']}")


# ---------------------------------------------------------------------------
# C-style casts of literals (found while observing character-literal values)

CASTS = [("uint", "'A'"), ("int", "'A'"), ("float", "'A'"), ("int", "'\\0'"), ("int", "~0"),
         ("uint", "~0u"), ("int", "~5"), ("int", "-5"), ("int", "65"), ("uint", "0x"),
         ("int64_t", "~0"), ("uint", "'\\x41'")]


def cast_part(report):
    res = []
    for i, (t, lit) in enumerate(CASTS):
        prog = write(f"cast{i}.slang", "void main()\n{\n    printf(\"%%lld\\n\", (int64_t)((%s)%s));\n"
                     "    printf(\"%%lld\\n\", (int64_t)(%s(%s)));\n}\n" % (t, lit, t, lit))
        _, out, err = run([SLANGI, prog])
        lines = out.strip().splitlines()
        res.append({"cast": f"({t}){lit}", "c_style": lines[0] if lines else err.strip()[:200],
                    "ctor_style": lines[1] if len(lines) > 1 else None})
    report["casts"] = res
    bad = [r for r in res if r["c_style"] != r["ctor_style"]]
    print(f"[casts] cases={len(res)} c_style_differs_from_ctor_style={len(bad)}")
    for r in bad:
        print(f"  {r['cast']}: (T)x -> {r['c_style']}  T(x) -> {r['ctor_style']}")


def main():
    quick = "--quick" in sys.argv
    out = None
    if "--json" in sys.argv:
        out = sys.argv[sys.argv.index("--json") + 1]
    oracle = Oracle()
    report = {}
    literal_part(oracle, quick, report)
    char_part(oracle, report)
    pp_part(oracle, report)
    cast_part(report)
    if out:
        with open(out, "w") as f:
            json.dump(report, f, indent=1)
    print("work dir:", WORK)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Differential tester for Slang interfaces, generics and link-time specialization.

Each generated program computes a list of integers `result(idx, x)` for idx in
0..K-1, where `x` is an input that is a run-time value on the compute targets.
A program is produced in up to four equivalent forms:

  M  hand-monomorphized: no interfaces or generics; concrete code only.
  S  static: generic functions/types with constraints, specialized by slangc.
  D  dynamic: interface-typed values whose concrete type depends on `x`.
  L  link-time: the concrete type / constant comes from another module through
     `extern` / `export`; main and lib are precompiled to .slang-module files
     and linked.

All forms of one program must print the same numbers.  The M form, run as a
host executable, is the reference.

Runners (each optional):
  exe     slangc -target exe, run the binary (L: link precompiled modules)
  slangi  the bytecode interpreter (single-file forms only)
  st      slang-test COMPARE_COMPUTE with targets cpu, llvm, vk (one file per
          target, expected values from the reference)
  cc      compile only: spirv (validated), hlsl, metal, wgsl

Usage:
  generics_diff.py gen  --out DIR --seed N --per-scenario K [--scenarios a,b]
  generics_diff.py run  --out DIR [--runners exe,slangi,cc] [--jobs J]
  generics_diff.py st   --out DIR --repo REPO     (slang-test pass)
  generics_diff.py report --out DIR
"""

import argparse
import json
import os
import random
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

REPO_DEFAULT = os.environ.get('SLANG_ROOT') or os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))

# --------------------------------------------------------------------------
# Program assembly helpers
# --------------------------------------------------------------------------


class Form:
    """One form of a program: a main source plus optional extra module files.

    `decls` is the text before `result`; `cases` is a list of expression
    strings (in terms of `x`), one per idx.  For L forms, `modules` maps a
    module name to its source and `lib` names the module that exports the
    link-time definitions."""

    def __init__(self, decls, cases, modules=None, lib=None, prelude_import=None):
        self.decls = decls
        self.cases = cases
        self.modules = modules or {}
        self.lib = lib
        self.prelude_import = prelude_import

    def result_fn(self):
        lines = ["int result(int idx, int x)", "{"]
        for i, c in enumerate(self.cases):
            lines.append("    if (idx == %d) return %s;" % (i, c))
        lines.append("    return -999;")
        lines.append("}")
        return "\n".join(lines)

    def body(self):
        head = ""
        if self.prelude_import:
            head = "import %s;\n" % self.prelude_import
        return head + self.decls.strip() + "\n\n" + self.result_fn() + "\n"


def host_driver(xs):
    return (
        "\n[noinline] void emit(int v) { printf(\"%%d\\n\", v); }\n"
        "export __extern_cpp int main()\n{\n"
        "    int xs[%d] = { %s };\n"
        "    for (int i = 0; i < %d; i++) emit(result(i, xs[i]));\n"
        "    return 0;\n}\n" % (len(xs), ", ".join(str(v) for v in xs), len(xs))
    )


def compute_driver(xs, target=None, expected=None):
    k = len(xs)
    head = ""
    if target:
        head = "//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type\n" % target
    s = head
    s += "//TEST_INPUT:ubuffer(data=[%s], stride=4):name inBuf\n" % " ".join(str(v) for v in xs)
    s += "RWStructuredBuffer<int> inBuf;\n"
    s += "//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name outputBuffer\n" % " ".join("0" for _ in xs)
    s += "RWStructuredBuffer<int> outputBuffer;\n\n"
    s += "[numthreads(1, 1, 1)]\nvoid computeMain()\n{\n"
    s += "    for (int i = 0; i < %d; i++) outputBuffer[i] = result(i, inBuf[i]);\n}\n" % k
    if expected is not None:
        s += "// CHECK: type: int32_t\n"
        for v in expected:
            s += "// CHECK-NEXT: {{^}}%d{{$}}\n" % v
    return s


# --------------------------------------------------------------------------
# Scenario generators.  Each returns (name, xs, {form: Form}).
# Bodies are linear expressions in small constants so no form overflows.
# --------------------------------------------------------------------------


def rc(rng, lo=1, hi=9):
    return rng.randint(lo, hi)


def lin(rng, f="this.f"):
    """A small expression in `f` (a field access) and `x`."""
    a, b, c = rc(rng), rc(rng), rc(rng, 0, 9)
    shape = rng.randint(0, 3)
    if shape == 0:
        return "%s * %d + x * %d + %d" % (f, a, b, c)
    if shape == 1:
        return "(%s + x) * %d - %d" % (f, a, c)
    if shape == 2:
        return "(x > %d ? %s * %d : x - %d)" % (c, f, a, b)
    return "%s - x * %d + %d" % (f, a, b * c)


def mono(expr, selfname="self"):
    return expr.replace("this.", selfname + ".")


def types_block(names):
    return names


def sc_basic(rng):
    """Interface with __init and two methods; generic function; existential."""
    n = rng.randint(2, 3)
    T = ["A%d" % i for i in range(n)]
    m0 = {t: lin(rng) for t in T}
    m1 = {t: lin(rng) for t in T}
    k2 = rc(rng)
    iface = "interface I\n{\n    __init(int v);\n    int m0(int x);\n    int m1(int x);\n}\n"
    structs = ""
    for t in T:
        structs += ("struct %s : I\n{\n    int f;\n    __init(int v) { f = v; }\n"
                    "    int m0(int x) { return %s; }\n    int m1(int x) { return %s; }\n}\n") % (t, m0[t], m1[t])
    gen = "int g<T : I>(T t, int x) { return t.m0(x) + %d * t.m1(x); }\n" % k2
    seeds = {t: rc(rng, 0, 20) for t in T}
    # M
    mdecl = ""
    for t in T:
        mdecl += "struct %s { int f; }\n" % t
        mdecl += "%s mk%s(int v) { %s r; r.f = v; return r; }\n" % (t, t, t)
        mdecl += "int %s_m0(%s self, int x) { return %s; }\n" % (t, t, mono(m0[t]))
        mdecl += "int %s_m1(%s self, int x) { return %s; }\n" % (t, t, mono(m1[t]))
        mdecl += "int g_%s(%s t, int x) { return %s_m0(t, x) + %d * %s_m1(t, x); }\n" % (t, t, t, k2, t)
    mcases, scases, dcases, lcases = [], [], [], []
    for t in T:
        mcases.append("g_%s(mk%s(x + %d), x)" % (t, t, seeds[t]))
        scases.append("g(%s(x + %d), x)" % (t, seeds[t]))
        dcases.append("gd(%s(x + %d), x)" % (t, seeds[t]))
    # dynamic choice among the types
    a, b = T[0], T[1]
    mcases.append("((x & 1) == 0 ? g_%s(mk%s(x), x) : g_%s(mk%s(x), x))" % (a, a, b, b))
    scases.append("((x & 1) == 0 ? g(%s(x), x) : g(%s(x), x))" % (a, b))
    dcases.append("gd(pick(x & 1, x), x)")
    # nested: result of one call seeds another
    mcases.append("g_%s(mk%s(g_%s(mk%s(x), x) %% 17), x)" % (b, b, a, a))
    scases.append("g<%s>(%s(g<%s>(%s(x), x) %% 17), x)" % (b, b, a, a))
    dcases.append("gd(pick(1, gd(pick(0, x), x) % 17), x)")
    common = iface + structs + gen
    ddecl = common + ("int gd(I t, int x) { return t.m0(x) + %d * t.m1(x); }\n" % k2)
    ddecl += "I pick(int k, int v)\n{\n    if (k == 0) return %s(v);\n    return %s(v);\n}\n" % (a, b)
    # L: Ext0 bound to A, Ext1 bound to B in lib
    lmain = "extern struct Ext0 : I;\nextern struct Ext1 : I;\n"
    lcases = ["g(Ext0(x + %d), x)" % seeds[a], "g(Ext1(x + %d), x)" % seeds[b]]
    lref = [mcases[0], mcases[1]]
    lib = "import common;\nexport struct Ext0 : I = %s;\nexport struct Ext1 : I = %s;\n" % (a, b)
    forms = {
        "M": Form(mdecl, mcases),
        "S": Form(common, scases),
        "D": Form(ddecl, dcases),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }
    return forms, {"L": lref}


def sc_default(rng):
    """Interface method with a default body; some types override it.
    Also calls the defaulted method directly on the concrete type."""
    n = 3
    T = ["A%d" % i for i in range(n)]
    over = {T[0]: False, T[1]: True, T[2]: rng.random() < 0.5}
    m0 = {t: lin(rng) for t in T}
    m1o = {t: lin(rng) for t in T}
    dk, dc = rc(rng), rc(rng, 0, 9)
    dflt = "this.m0(x) * %d + %d" % (dk, dc)
    iface = "interface I\n{\n    __init(int v);\n    int m0(int x);\n    int m1(int x) { return %s; }\n}\n" % dflt
    structs = ""
    for t in T:
        structs += "struct %s : I\n{\n    int f;\n    __init(int v) { f = v; }\n    int m0(int x) { return %s; }\n" % (t, m0[t])
        if over[t]:
            structs += "    override int m1(int x) { return %s; }\n" % m1o[t]
        structs += "}\n"
    gen = "int g<T : I>(T t, int x) { return t.m1(x) * 3 + t.m0(x); }\n"
    mdecl = ""
    for t in T:
        mdecl += "struct %s { int f; }\n%s mk%s(int v) { %s r; r.f = v; return r; }\n" % (t, t, t, t)
        mdecl += "int %s_m0(%s self, int x) { return %s; }\n" % (t, t, mono(m0[t]))
        if over[t]:
            mdecl += "int %s_m1(%s self, int x) { return %s; }\n" % (t, t, mono(m1o[t]))
        else:
            mdecl += "int %s_m1(%s self, int x) { return %s_m0(self, x) * %d + %d; }\n" % (t, t, t, dk, dc)
        mdecl += "int g_%s(%s t, int x) { return %s_m1(t, x) * 3 + %s_m0(t, x); }\n" % (t, t, t, t)
    mc, scs, dcs = [], [], []
    for t in T:
        mc.append("g_%s(mk%s(x + 1), x)" % (t, t))
        scs.append("g(%s(x + 1), x)" % t)
        dcs.append("gd(%s(x + 1), x)" % t)
        # direct call on the concrete type
        mc.append("%s_m1(mk%s(x), x + 2)" % (t, t))
        scs.append("%s(x).m1(x + 2)" % t)
        dcs.append("%s(x).m1(x + 2)" % t)
    mc.append("((x & 1) == 0 ? g_%s(mk%s(x), x) : g_%s(mk%s(x), x))" % (T[0], T[0], T[1], T[1]))
    scs.append("((x & 1) == 0 ? g(%s(x), x) : g(%s(x), x))" % (T[0], T[1]))
    dcs.append("gd(pick(x & 1, x), x)")
    common = iface + structs + gen
    ddecl = common + "int gd(I t, int x) { return t.m1(x) * 3 + t.m0(x); }\n"
    ddecl += "I pick(int k, int v)\n{\n    if (k == 0) return %s(v);\n    return %s(v);\n}\n" % (T[0], T[1])
    lmain = "extern struct Ext0 : I;\nextern struct Ext1 : I;\n"
    lcases = ["g(Ext0(x + 1), x)", "g(Ext1(x + 1), x)", "Ext0(x).m1(x + 2)", "Ext1(x).m1(x + 2)"]
    lref = [mc[0], mc[2], mc[1], mc[3]]
    lib = "import common;\nexport struct Ext0 : I = %s;\nexport struct Ext1 : I = %s;\n" % (T[0], T[1])
    return {
        "M": Form(mdecl, mc),
        "S": Form(common, scs),
        "D": Form(ddecl, dcs),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_extension(rng):
    """Conformance added by `extension`, plus a generic extension
    `extension<T : I> T : J` whose method calls the I requirement."""
    T = ["A0", "A1"]
    m0 = {t: lin(rng) for t in T}
    jk, jc = rc(rng), rc(rng, 0, 9)
    iface = "interface I\n{\n    __init(int v);\n    int m0(int x);\n}\ninterface J\n{\n    int n(int x);\n}\n"
    structs = ""
    for t in T:
        structs += "struct %s\n{\n    int f;\n}\n" % t
        structs += "extension %s : I\n{\n    __init(int v) { f = v; }\n    int m0(int x) { return %s; }\n}\n" % (t, m0[t])
    gext = "extension<T : I> T : J\n{\n    int n(int x) { return this.m0(x) * %d + x + %d; }\n}\n" % (jk, jc)
    gen = "int g<T : I>(T t, int x) { return t.m0(x) + 1; }\nint h<U : J>(U u, int x) { return u.n(x) * 2; }\n"
    mdecl = ""
    for t in T:
        mdecl += "struct %s { int f; }\n%s mk%s(int v) { %s r; r.f = v; return r; }\n" % (t, t, t, t)
        mdecl += "int %s_m0(%s self, int x) { return %s; }\n" % (t, t, mono(m0[t]))
        mdecl += "int %s_n(%s self, int x) { return %s_m0(self, x) * %d + x + %d; }\n" % (t, t, t, jk, jc)
    mc, scs, dcs = [], [], []
    for t in T:
        mc += ["%s_m0(mk%s(x), x) + 1" % (t, t), "%s_n(mk%s(x + 3), x) * 2" % (t, t), "%s_n(mk%s(x), x + 1)" % (t, t)]
        scs += ["g(%s(x), x)" % t, "h(%s(x + 3), x)" % t, "%s(x).n(x + 1)" % t]
        dcs += ["gd(%s(x), x)" % t, "hd(%s(x + 3), x)" % t, "%s(x).n(x + 1)" % t]
    mc.append("((x & 1) == 0 ? %s_n(mk%s(x), x) * 2 : %s_n(mk%s(x), x) * 2)" % (T[0], T[0], T[1], T[1]))
    scs.append("((x & 1) == 0 ? h(%s(x), x) : h(%s(x), x))" % (T[0], T[1]))
    dcs.append("hd(pickJ(x & 1, x), x)")
    common = iface + structs + gext + gen
    ddecl = common + "int gd(I t, int x) { return t.m0(x) + 1; }\nint hd(J u, int x) { return u.n(x) * 2; }\n"
    ddecl += "J pickJ(int k, int v)\n{\n    if (k == 0) return %s(v);\n    return %s(v);\n}\n" % (T[0], T[1])
    lmain = "extern struct Ext0 : I;\n"
    lcases = ["g(Ext0(x), x)", "h(Ext0(x + 3), x)", "Ext0(x).n(x + 1)"]
    lref = mc[0:3]
    lib = "import common;\nexport struct Ext0 : I = %s;\n" % T[0]
    return {
        "M": Form(mdecl, mc),
        "S": Form(common, scs),
        "D": Form(ddecl, dcs),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_static(rng):
    """Static method and static const requirements; `This` returning method;
    link-time constant used as a value and as a generic value argument."""
    T = ["A0", "A1"]
    K = {t: rc(rng, 1, 20) for t in T}
    sm = {t: "x * %d + %d" % (rc(rng), rc(rng)) for t in T}
    st = {t: rc(rng) for t in T}
    kc = rc(rng, 2, 6)
    iface = ("interface I\n{\n    static int s(int x);\n    static const int K;\n"
             "    This step(int x);\n    int get();\n}\n")
    structs = ""
    for t in T:
        structs += ("struct %s : I\n{\n    int f;\n    static int s(int x) { return %s; }\n"
                    "    static const int K = %d;\n"
                    "    %s step(int x) { %s r; r.f = f * 2 + x * %d; return r; }\n"
                    "    int get() { return f; }\n}\n") % (t, sm[t], K[t], t, t, st[t])
    vstruct = "struct V<let N : int> { int f; int get(int x) { return x * N + f; } }\n"
    gen = ("int g<T : I>(int x) { return T.s(x) + T.K; }\n"
           "int h<T : I>(T t, int x) { return t.step(x).step(x + 1).get(); }\n"
           "int arr<T : I>(int x) { int a[T.K]; for (int i = 0; i < T.K; i++) a[i] = i * x; return a[T.K - 1]; }\n")
    mdecl = ""
    for t in T:
        mdecl += "struct %s { int f; }\n" % t
        mdecl += "int %s_s(int x) { return %s; }\n" % (t, sm[t])
        mdecl += "%s %s_step(%s self, int x) { %s r; r.f = self.f * 2 + x * %d; return r; }\n" % (t, t, t, t, st[t])
    mdecl += "struct V%d { int f; int get(int x) { return x * %d + f; } }\n" % (kc, kc)
    mc, scs = [], []
    for t in T:
        mc += ["%s_s(x) + %d" % (t, K[t]),
               "%s_step(%s_step(mk(x), x), x + 1).f" % (t, t) if False else None,
               "(%d - 1) * x" % K[t]]
        scs += ["g<%s>(x)" % t, None, "arr<%s>(x)" % t]
    # step chain needs a maker
    for t in T:
        mdecl += "%s mk%s(int v) { %s r; r.f = v; return r; }\n" % (t, t, t)
    mc2, sc2 = [], []
    for i, t in enumerate(T):
        mc2 += [mc[3 * i], "%s_step(%s_step(mk%s(x), x), x + 1).f" % (t, t, t), mc[3 * i + 2]]
        sc2 += [scs[3 * i], "h(mk%s(x), x)" % t, scs[3 * i + 2]]
    common_extra = "".join("%s mk%s(int v) { %s r; r.f = v; return r; }\n" % (t, t, t) for t in T)
    mc2.append("V%d(x).get(x + 1)" % kc)
    sc2.append("V<kC>(x).get(x + 1)")
    common = iface + structs + vstruct + gen + common_extra
    sdecl = common + "static const int kC = %d;\n" % kc
    lmain = "extern struct Ext0 : I;\nextern static const int kC;\n"
    lcases = ["g<Ext0>(x)", "arr<Ext0>(x)", "V<kC>(x).get(x + 1)", "kC * x"]
    lref = [mc2[0], mc2[2], mc2[-1], "%d * x" % kc]
    lib = "import common;\nexport struct Ext0 : I = %s;\nexport static const int kC = %d;\n" % (T[0], kc)
    # V<kC> where V is defined with a field 'f' and constructed as V(x): give V an init
    return {
        "M": Form(mdecl, mc2),
        "S": Form(sdecl, sc2),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_assoc(rng):
    """Associated type with its own interface; generic code builds and reads
    values of T.R; one type uses a nested struct, the other a typealias."""
    T = ["A0", "A1"]
    rk = {t: rc(rng) for t in T}
    gk = {t: rc(rng) for t in T}
    iface = ("interface IVal\n{\n    __init(int v);\n    int get();\n}\n"
             "interface I\n{\n    associatedtype R : IVal;\n    __init(int v);\n    R mk(int x);\n    int use(R r);\n}\n")
    vals = "struct Val1 : IVal\n{\n    int v;\n    __init(int a) { v = a * %d; }\n    int get() { return v + 1; }\n}\n" % gk[T[1]]
    structs = ("struct A0 : I\n{\n    struct R : IVal\n    {\n        int v;\n        __init(int a) { v = a + %d; }\n"
               "        int get() { return v * 2; }\n    }\n    int f;\n    __init(int v) { f = v; }\n"
               "    R mk(int x) { return R(f + x); }\n    int use(R r) { return r.get() + f * %d; }\n}\n") % (gk[T[0]], rk[T[0]])
    structs += ("struct A1 : I\n{\n    typealias R = Val1;\n    int f;\n    __init(int v) { f = v; }\n"
                "    R mk(int x) { return R(f - x); }\n    int use(R r) { return r.get() - f * %d; }\n}\n") % rk[T[1]]
    gen = ("int g<T : I>(T t, int x) { T.R r = t.mk(x); return t.use(r) + r.get(); }\n"
           "int h<T : I>(T t, int x) { T.R r = T.R(x); return t.use(r); }\n"
           "int k<T : I, U : IVal>(T t, int x) where T.R == U { U u = t.mk(x); return u.get() * 3; }\n")
    mdecl = ("int A0R_get(int v) { return v * 2; }\nint A0R_make(int a) { return a + %d; }\n"
             "int Val1_get(int v) { return v + 1; }\nint Val1_make(int a) { return a * %d; }\n") % (gk[T[0]], gk[T[1]])
    mdecl += "int A0_use(int f, int rv) { return A0R_get(rv) + f * %d; }\n" % rk[T[0]]
    mdecl += "int A1_use(int f, int rv) { return Val1_get(rv) - f * %d; }\n" % rk[T[1]]
    mc = ["A0_use(x, A0R_make(x + x)) + A0R_get(A0R_make(x + x))",
          "A1_use(x + 2, Val1_make(x + 2 - x)) + Val1_get(Val1_make(x + 2 - x))",
          "A0_use(x, A0R_make(x + 1))",
          "A1_use(x, Val1_make(x + 1))",
          "A0R_get(A0R_make(x + x)) * 3",
          "Val1_get(Val1_make(x - x)) * 3",
          "((x & 1) == 0 ? A0_use(x, A0R_make(x + x)) + A0R_get(A0R_make(x + x)) : A1_use(x, Val1_make(x - x)) + Val1_get(Val1_make(x - x)))"]
    scs = ["g(A0(x), x)", "g(A1(x + 2), x)", "h(A0(x), x + 1)", "h(A1(x), x + 1)",
           "k<A0, A0.R>(A0(x), x)", "k<A1, Val1>(A1(x), x)",
           "((x & 1) == 0 ? g(A0(x), x) : g(A1(x), x))"]
    dcs = ["gd(A0(x), x)", "gd(A1(x + 2), x)", "h(A0(x), x + 1)", "h(A1(x), x + 1)",
           "k<A0, A0.R>(A0(x), x)", "k<A1, Val1>(A1(x), x)", "gd(pick(x & 1, x), x)"]
    common = iface + vals + structs + gen
    ddecl = common + "int gd(I t, int x) { return g(t, x); }\n"
    ddecl += "I pick(int k, int v)\n{\n    if (k == 0) return A0(v);\n    return A1(v);\n}\n"
    lmain = "extern struct Ext0 : I;\nextern struct Ext1 : I;\n"
    lcases = ["g(Ext0(x), x)", "g(Ext1(x + 2), x)", "h(Ext0(x), x + 1)", "h(Ext1(x), x + 1)"]
    lref = mc[0:4]
    lib = "import common;\nexport struct Ext0 : I = A0;\nexport struct Ext1 : I = A1;\n"
    return {
        "M": Form(mdecl, mc),
        "S": Form(common, scs),
        "D": Form(ddecl, dcs),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_geniface(rng):
    """Generic interface IOp<T>, constraint through it, and a generic struct
    W<T : I> that itself conforms (nested generics W<W<A>>)."""
    a1, a2, wk = rc(rng), rc(rng), rc(rng)
    iface = ("interface IOp<T>\n{\n    T ap(T a, int x);\n}\n"
             "interface I\n{\n    __init(int v);\n    int m0(int x);\n}\n")
    structs = ("struct Add : IOp<int>\n{\n    int ap(int a, int x) { return a + x * %d; }\n}\n"
               "struct Mul : IOp<int>\n{\n    int ap(int a, int x) { return a * %d - x; }\n}\n") % (a1, a2)
    structs += ("struct A : I\n{\n    int f;\n    __init(int v) { f = v; }\n    int m0(int x) { return f + x; }\n}\n"
                "struct W<T : I> : I\n{\n    T inner;\n    __init(int v) { inner = T(v + 1); }\n"
                "    int m0(int x) { return inner.m0(x) * %d + 1; }\n}\n") % wk
    gen = ("int app<E, O : IOp<E>>(O o, E a, int x) { return 0; }\n"
           "int app2<O : IOp<int>>(O o, int a, int x) { return o.ap(o.ap(a, x), x + 1); }\n"
           "int g<T : I>(T t, int x) { return t.m0(x); }\n")
    mdecl = ("int Add_ap(int a, int x) { return a + x * %d; }\nint Mul_ap(int a, int x) { return a * %d - x; }\n"
             "int A_m0(int f, int x) { return f + x; }\n"
             "int W1(int v, int x) { return A_m0(v + 1, x) * %d + 1; }\n"
             "int W2(int v, int x) { return W1(v + 1, x) * %d + 1; }\n") % (a1, a2, wk, wk)
    mc = ["Add_ap(Add_ap(x, x), x + 1)", "Mul_ap(Mul_ap(x, x), x + 1)", "A_m0(x, x)", "W1(x, x)", "W2(x, x + 2)",
          "((x & 1) == 0 ? W1(x, x) : W2(x, x))"]
    scs = ["app2(Add(), x, x)", "app2(Mul(), x, x)", "g(A(x), x)", "g(W<A>(x), x)", "g(W<W<A>>(x), x + 2)",
           "((x & 1) == 0 ? g(W<A>(x), x) : g(W<W<A>>(x), x))"]
    dcs = ["app2d(Add(), x, x)", "app2d(Mul(), x, x)", "gd(A(x), x)", "gd(W<A>(x), x)", "gd(W<W<A>>(x), x + 2)",
           "gd(pick(x & 1, x), x)"]
    common = iface + structs + gen
    ddecl = common + ("int app2d(IOp<int> o, int a, int x) { return o.ap(o.ap(a, x), x + 1); }\n"
                      "int gd(I t, int x) { return t.m0(x); }\n"
                      "I pick(int k, int v)\n{\n    if (k == 0) return W<A>(v);\n    return W<W<A>>(v);\n}\n")
    lmain = "extern struct Ext0 : I;\n"
    lcases = ["g(Ext0(x), x)", "g(W<Ext0>(x), x)"]
    lref = ["W1(x, x)", "W2(x, x)"]
    lib = "import common;\nexport struct Ext0 : I = W<A>;\n"
    return {
        "M": Form(mdecl, mc),
        "S": Form(common, scs),
        "D": Form(ddecl, dcs),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_diamond(rng):
    """Interface inheritance with a diamond IA <- IB, IC <- ID."""
    ka, kb, kc = rc(rng), rc(rng), rc(rng)
    iface = ("interface IA\n{\n    int a(int x);\n}\ninterface IB : IA\n{\n    int b(int x);\n}\n"
             "interface IC : IA\n{\n    int c(int x);\n}\ninterface ID : IB, IC\n{\n    __init(int v);\n}\n")
    structs = ("struct S : ID\n{\n    int f;\n    __init(int v) { f = v; }\n    int a(int x) { return f * %d + x; }\n"
               "    int b(int x) { return this.a(x) + %d; }\n    int c(int x) { return x * %d - f; }\n}\n") % (ka, kb, kc)
    structs += ("struct S2 : ID\n{\n    int f;\n    __init(int v) { f = v; }\n    int a(int x) { return f - x; }\n"
                "    int b(int x) { return x * 2; }\n    int c(int x) { return f + %d; }\n}\n") % kc
    gen = ("int ga<T : IA>(T t, int x) { return t.a(x); }\n"
           "int gb<T : IB>(T t, int x) { return t.b(x) + ga(t, x); }\n"
           "int gc<T : IC>(T t, int x) { return t.c(x) + ga(t, x + 1); }\n"
           "int gd_<T : ID>(T t, int x) { return gb(t, x) * 2 + gc(t, x) + t.a(x); }\n")
    mdecl = ("int S_a(int f, int x) { return f * %d + x; }\nint S_b(int f, int x) { return S_a(f, x) + %d; }\n"
             "int S_c(int f, int x) { return x * %d - f; }\n"
             "int S2_a(int f, int x) { return f - x; }\nint S2_b(int f, int x) { return x * 2; }\n"
             "int S2_c(int f, int x) { return f + %d; }\n") % (ka, kb, kc, kc)
    for t in ["S", "S2"]:
        mdecl += ("int %s_gd(int f, int x) { return (%s_b(f, x) + %s_a(f, x)) * 2 + (%s_c(f, x) + %s_a(f, x + 1)) + %s_a(f, x); }\n"
                  % (t, t, t, t, t, t))
    mc = ["S_gd(x, x)", "S2_gd(x + 1, x)", "S_b(x, x) + S_a(x, x)", "((x & 1) == 0 ? S_gd(x, x) : S2_gd(x, x))"]
    scs = ["gd_(S(x), x)", "gd_(S2(x + 1), x)", "gb(S(x), x)", "((x & 1) == 0 ? gd_(S(x), x) : gd_(S2(x), x))"]
    dcs = ["gdd(S(x), x)", "gdd(S2(x + 1), x)", "gbd(S(x), x)", "gdd(pick(x & 1, x), x)"]
    common = iface + structs + gen
    ddecl = common + ("int gad(IA t, int x) { return t.a(x); }\nint gbd(IB t, int x) { return t.b(x) + gad(t, x); }\n"
                      "int gcd(IC t, int x) { return t.c(x) + gad(t, x + 1); }\n"
                      "int gdd(ID t, int x) { return gbd(t, x) * 2 + gcd(t, x) + t.a(x); }\n"
                      "ID pick(int k, int v)\n{\n    if (k == 0) return S(v);\n    return S2(v);\n}\n")
    lmain = "extern struct Ext0 : ID;\n"
    lcases = ["gd_(Ext0(x), x)", "gb(Ext0(x), x)"]
    lref = [mc[0], mc[2]]
    lib = "import common;\nexport struct Ext0 : ID = S;\n"
    return {
        "M": Form(mdecl, mc),
        "S": Form(common, scs),
        "D": Form(ddecl, dcs),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_propsub(rng):
    """Property and subscript requirements, plus a free generic operator over
    an interface method (the supported way to write an operator requirement)."""
    k1, k2 = rc(rng), rc(rng)
    iface = ("interface I\n{\n    __init(int v);\n    property int p { get; set; }\n"
             "    __subscript(int i) -> int { get; }\n    This add(This o);\n}\n"
             "T operator+<T : I>(T a, T b) { return a.add(b); }\n")
    structs = ("struct A : I\n{\n    int f;\n    __init(int v) { f = v; }\n"
               "    property int p { get { return f * %d; } set { f = newValue + 1; } }\n"
               "    __subscript(int i) -> int { get { return f + i * %d; } }\n"
               "    A add(A o) { return A(f * 2 + o.f); }\n}\n") % (k1, k2)
    structs += ("struct B : I\n{\n    int f;\n    __init(int v) { f = v; }\n"
                "    property int p { get { return f - 1; } set { f = newValue * 2; } }\n"
                "    __subscript(int i) -> int { get { return f * i; } }\n"
                "    B add(B o) { return B(f - o.f); }\n}\n")
    gen = ("int g<T : I>(T t, int x) { T u = t; u.p = x; return u.p + u[x] + t[2]; }\n"
           "int h<T : I>(T a, T b) { T c = a + b + a; return c.p; }\n")
    mdecl = ("int A_p(int f) { return f * %d; }\nint A_set(int v) { return v + 1; }\nint A_sub(int f, int i) { return f + i * %d; }\n"
             "int A_add(int f, int o) { return f * 2 + o; }\n"
             "int B_p(int f) { return f - 1; }\nint B_set(int v) { return v * 2; }\nint B_sub(int f, int i) { return f * i; }\n"
             "int B_add(int f, int o) { return f - o; }\n") % (k1, k2)
    mc = ["A_p(A_set(x)) + A_sub(A_set(x), x) + A_sub(x + 1, 2)",
          "B_p(B_set(x)) + B_sub(B_set(x), x) + B_sub(x + 1, 2)",
          "A_p(A_add(A_add(x, x + 3), x))",
          "B_p(B_add(B_add(x, x + 3), x))"]
    scs = ["g(A(x + 1), x)", "g(B(x + 1), x)", "h(A(x), A(x + 3))", "h(B(x), B(x + 3))"]
    dcs = ["gd(A(x + 1), x)", "gd(B(x + 1), x)", "h(A(x), A(x + 3))", "h(B(x), B(x + 3))"]
    common = iface + structs + gen
    ddecl = common + "int gd(I t, int x) { I u = t; u.p = x; return u.p + u[x] + t[2]; }\n"
    lmain = "extern struct Ext0 : I;\n"
    lcases = ["g(Ext0(x + 1), x)", "h(Ext0(x), Ext0(x + 3))"]
    lref = [mc[0], mc[2]]
    lib = "import common;\nexport struct Ext0 : I = A;\n"
    return {
        "M": Form(mdecl, mc),
        "S": Form(common, scs),
        "D": Form(ddecl, dcs),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_variadic(rng):
    """Variadic type pack constrained by an interface, and a value pack."""
    ks = [rc(rng) for _ in range(3)]
    iface = "interface I\n{\n    __init(int v);\n    int m0(int x);\n}\n"
    structs = ""
    for i, k in enumerate(ks):
        structs += "struct A%d : I\n{\n    int f;\n    __init(int v) { f = v; }\n    int m0(int x) { return f * %d + x; }\n}\n" % (i, k)
    gen = ("void acc(inout int s, int v) { s = s * 3 + v; }\n"
           "int sumAll<each T : I>(int x, expand each T args) { int s = 0; expand acc(s, (each args).m0(x)); return s; }\n"
           "int sumV<let each D : int>(int x) { int s = 0; expand acc(s, (each D) * x); return s; }\n"
           "int cnt<each T>() { return countof(T); }\n")
    mdecl = "".join("int A%d_m0(int f, int x) { return f * %d + x; }\n" % (i, k) for i, k in enumerate(ks))
    mc = ["((0 * 3 + A0_m0(x, x)) * 3 + A1_m0(x + 1, x)) * 3 + A2_m0(x + 2, x)",
          "(0 * 3 + A2_m0(x, x)) * 3 + A2_m0(x, x)",
          "0",
          "((0 * 3 + 2 * x) * 3 + 5 * x) * 3 + 7 * x",
          "3"]
    scs = ["sumAll(x, A0(x), A1(x + 1), A2(x + 2))", "sumAll(x, A2(x), A2(x))", "sumAll(x)",
           "sumV<2, 5, 7>(x)", "cnt<int, A0, float>()"]
    common = iface + structs + gen
    lmain = "extern struct Ext0 : I;\n"
    lcases = ["sumAll(x, Ext0(x), A1(x + 1), A2(x + 2))"]
    lref = [mc[0]]
    lib = "import common;\nexport struct Ext0 : I = A0;\n"
    return {
        "M": Form(mdecl, mc),
        "S": Form(common, scs),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_builtin(rng):
    """Builtin interfaces IArithmetic, IInteger, IFloat, IComparable."""
    a, b = rc(rng), rc(rng)
    gen = ("T ar<T : IArithmetic>(T p, T q) { return p * q + p - q / T(%d); }\n"
           "T it<T : IInteger>(T p, T q) { return (p ^ q) + (p & T(%d)) + q.shl(1); }\n"
           "T fl<T : IFloat>(T p, T q) { return p * T(0.5) + q; }\n"
           "bool cmpl<T : IComparable>(T p, T q) { return p.lessThan(q); }\n") % (a, b)
    mdecl = ""
    mc = ["x * (x + %d) + x - (x + %d) / %d" % (b, b, a),
          "int(uint(x) * uint(x + 1) + uint(x) - uint(x + 1) / %du)" % a,
          "(x ^ (x + 3)) + (x & %d) + ((x + 3) << 1)" % b,
          "int(int16_t(x) * int16_t(2) + int16_t(x) - int16_t(2) / int16_t(%d))" % a,
          "int(float(x) * 0.5f + 2.0f)",
          "(x < 7) ? 1 : 0"]
    scs = ["ar(x, x + %d)" % b,
           "int(ar(uint(x), uint(x + 1)))",
           "it(x, x + 3)",
           "int(ar(int16_t(x), int16_t(2)))",
           "int(fl(float(x), 2.0f))",
           "cmpl(x, 7) ? 1 : 0"]
    return {
        "M": Form(mdecl, mc),
        "S": Form(gen, scs),
    }, {}


def sc_isas(rng):
    """`is` / `as` on interface-typed values and on generic parameters."""
    k = rc(rng)
    iface = "interface I\n{\n    __init(int v);\n    int m0(int x);\n}\n"
    structs = ("struct A : I\n{\n    int f;\n    __init(int v) { f = v; }\n    int m0(int x) { return f + x; }\n}\n"
               "struct B : I\n{\n    int f;\n    __init(int v) { f = v; }\n    int m0(int x) { return f * %d; }\n}\n") % k
    gen = ("int classify(I v, int x)\n{\n    if (let a = v as A) return a.f * 100 + 1;\n"
           "    if (v is B) return (v as B).value.f * 100 + 2;\n    return -1;\n}\n"
           "int gclass<T : I>(T v)\n{\n    if (T is A) return 1;\n    if (v is B) return 2;\n    return 3;\n}\n"
           "I pick(int k, int v)\n{\n    if (k == 0) return A(v);\n    return B(v);\n}\n")
    mc = ["x * 100 + 1", "x * 100 + 2", "((x & 1) == 0) ? x * 100 + 1 : x * 100 + 2", "1", "2"]
    scs = ["classify(A(x), x)", "classify(B(x), x)", "classify(pick(x & 1, x), x)", "gclass(A(x))", "gclass(B(x))"]
    return {
        "M": Form("", mc),
        "D": Form(iface + structs + gen, scs),
    }, {}


def sc_resolve(rng):
    """Which member is called.  The M form encodes the spec reading
    (types-extension.md:296-298: when declarations share a signature, the one in
    the concrete type takes precedence; an interface default is replaced by an
    implementation the type provides, here through a plain extension)."""
    k1, k2, k3 = rc(rng), rc(rng), rc(rng)
    decl = ("interface I\n{\n    __init(int v);\n    int req(int x);\n    int dflt(int x) { return x + %d; }\n}\n"
            "struct S : I\n{\n    int f;\n    __init(int v) { f = v; }\n    int req(int x) { return f + x; }\n"
            "    int own(int x) { return f * %d; }\n}\n"
            "extension S\n{\n    int dflt(int x) { return x * %d; }\n}\n"
            "extension<T : I> T\n{\n    int own(int x) { return -1000 - x; }\n}\n"
            "int gOwn<T : I>(T t, int x) { return t.own(x); }\n"
            "int gDflt<T : I>(T t, int x) { return t.dflt(x); }\n"
            "int dDflt(I t, int x) { return t.dflt(x); }\n") % (k1, k2, k3)
    mdecl = ""
    mc = ["x * %d" % k2, "x * %d" % k2, "x * %d" % k3, "x * %d" % k3, "x * %d" % k3]
    scs = ["S(x).own(x)", "gOwn(S(x), x)", "S(x).dflt(x)", "gDflt(S(x), x)", "dDflt(S(x), x)"]
    return {"M": Form(mdecl, mc), "S": Form(decl, scs)}, {}


def sc_valparam(rng):
    """Generic value parameters: in types, functions, inferred from a type,
    computed (N + 1), and supplied by a link-time constant."""
    kc = rc(rng, 2, 6)
    iface = "interface I\n{\n    __init(int v);\n    int m0(int x);\n}\n"
    decl = iface + ("struct V<let N : int> : I\n{\n    int f;\n    __init(int v) { f = v; }\n"
                    "    int m0(int x) { return f * N + x; }\n}\n"
                    "int g<T : I>(T t, int x) { return t.m0(x); }\n"
                    "int gv<let N : int>(int x) { return x * N + N; }\n"
                    "int gsum<let N : int>(int x) { int s = 0; for (int i = 0; i < N; i++) s += i * x; return s; }\n"
                    "int arrLast<let N : int>(int x) { int a[N]; for (int i = 0; i < N; i++) a[i] = i + x; return a[N - 1]; }\n"
                    "V<N + 1> chain<let N : int>(int v) { return V<N + 1>(v); }\n"
                    "int infer<let N : int>(V<N> v, int x) { return N * 10 + v.m0(x); }\n"
                    "int bsel<let B : bool>(int x) { return B ? x * 2 : x * 3; }\n")
    mdecl = ""
    mc = ["x * 3 + x", "x * 5 + 5", "x * 6", "x + 3", "x * 3 + x",
          "70 + x * 7 + x", "x * %d + x" % (2 * kc), "x * 2", "x * 3", "x * %d + %d" % (kc, kc)]
    scs = ["g(V<3>(x), x)", "gv<5>(x)", "gsum<4>(x)", "arrLast<4>(x)", "chain<2>(x).m0(x)",
           "infer(V<7>(x), x)", "g(V<kC * 2>(x), x)", "bsel<true>(x)", "bsel<(1 > 2)>(x)", "gv<kC>(x)"]
    sdecl = decl + "static const int kC = %d;\n" % kc
    lmain = "extern static const int kC;\n"
    lcases = ["g(V<kC * 2>(x), x)", "gv<kC>(x)", "arrLast<kC>(x)", "gsum<kC>(x)"]
    lref = ["x * %d + x" % (2 * kc), "x * %d + %d" % (kc, kc), "x + %d" % (kc - 1),
            "x * %d" % (kc * (kc - 1) // 2)]
    lib = "export static const int kC = %d;\n" % kc
    return {
        "M": Form(mdecl, mc),
        "S": Form(sdecl, scs),
        "L": Form(lmain, lcases, modules={"common": decl, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": lref}


def sc_initreq(rng):
    """__init requirements: `T t;`, `T()`, `T t = {a, b}`, `T(a, b)`."""
    d0, m = rc(rng, 1, 50), rc(rng, 2, 20)
    iface = "interface I\n{\n    __init();\n    __init(int a, int b);\n    int get();\n}\n"
    structs = ("struct A : I\n{\n    int f;\n    __init() { f = %d; }\n    __init(int a, int b) { f = a * %d + b; }\n"
               "    int get() { return f; }\n}\n") % (d0, m)
    gen = ("int g0<T : I>() { T t; return t.get(); }\n"
           "int g1<T : I>() { T t = T(); return t.get(); }\n"
           "int g2<T : I>(int x) { T t = { x, 2 }; return t.get(); }\n"
           "int g3<T : I>(int x) { T t = T(x, 3); return t.get(); }\n")
    common = iface + structs + gen
    mc = [str(d0), str(d0), "x * %d + 2" % m, "x * %d + 3" % m]
    scs = ["g0<A>()", "g1<A>()", "g2<A>(x)", "g3<A>(x)"]
    lmain = "extern struct Ext0 : I;\n"
    lcases = ["g0<Ext0>()", "g1<Ext0>()", "g2<Ext0>(x)", "g3<Ext0>(x)"]
    lib = "import common;\nexport struct Ext0 : I = A;\n"
    return {
        "M": Form("", mc),
        "S": Form(common, scs),
        "L": Form(lmain, lcases, modules={"common": common, "lib": lib}, lib="lib", prelude_import="common"),
    }, {"L": mc}


def sc_genmethod(rng):
    """Generic method requirement in an interface; `where optional`;
    extension of a generic struct adding a conformance."""
    k, b1, b2 = rc(rng), rc(rng), rc(rng)
    decl = ("interface IBar\n{\n    int bar(int x);\n}\n"
            "interface IFoo\n{\n    int compute<U : IBar>(U u, int x);\n}\n"
            "struct B1 : IBar\n{\n    int bar(int x) { return x * %d; }\n}\n"
            "struct B2 : IBar\n{\n    int bar(int x) { return x + %d; }\n}\n"
            "struct F : IFoo\n{\n    int k;\n    int compute<U : IBar>(U u, int x) { return u.bar(x) * k + 1; }\n}\n"
            "int g<T : IFoo, U : IBar>(T t, U u, int x) { return t.compute(u, x); }\n"
            "int opt<T>(T a, int x) where optional T : IBar\n{\n    if (T is IBar) return a.bar(x) + 1000;\n    return -1;\n}\n"
            "struct W<T : IBar>\n{\n    T inner;\n}\n"
            "interface J\n{\n    int n(int x);\n}\n"
            "extension<T : IBar> W<T> : J\n{\n    int n(int x) { return inner.bar(x) + 100; }\n}\n"
            "int h<U : J>(U u, int x) { return u.n(x); }\n") % (b1, b2)
    mc = ["(x * %d) * %d + 1" % (b1, k), "(x + %d) * %d + 1" % (b2, k), "x * %d + 1000" % b1, "-1",
          "x + %d + 100" % b2, "x * %d + 100" % b1]
    scs = ["g(F(%d), B1(), x)" % k, "g(F(%d), B2(), x)" % k, "opt(B1(), x)", "opt(x, x)",
           "h(W<B2>(B2()), x)", "W<B1>(B1()).n(x)"]
    dcs = ["gd(F(%d), x, 0)" % k, "gd(F(%d), x, 1)" % k, "opt(B1(), x)", "opt(x, x)", "hd(W<B2>(B2()), x)",
           "hd(W<B1>(B1()), x)"]
    ddecl = decl + ("int gd(IFoo t, int x, int which) { if (which == 0) return t.compute(B1(), x); return t.compute(B2(), x); }\n"
                    "int hd(J u, int x) { return u.n(x); }\n")
    return {"M": Form("", mc), "S": Form(decl, scs), "D": Form(ddecl, dcs)}, {}


SCENARIOS = {
    "resolve": sc_resolve,
    "valparam": sc_valparam,
    "initreq": sc_initreq,
    "genmethod": sc_genmethod,
    "basic": sc_basic,
    "default": sc_default,
    "extension": sc_extension,
    "static": sc_static,
    "assoc": sc_assoc,
    "geniface": sc_geniface,
    "diamond": sc_diamond,
    "propsub": sc_propsub,
    "variadic": sc_variadic,
    "builtin": sc_builtin,
    "isas": sc_isas,
}


# --------------------------------------------------------------------------
# Generation
# --------------------------------------------------------------------------


def gen(args):
    out = args.out
    os.makedirs(out, exist_ok=True)
    names = args.scenarios.split(",") if args.scenarios else list(SCENARIOS)
    index = []
    for name in names:
        for i in range(args.per_scenario):
            seed = args.seed * 100003 + hash_name(name) * 1009 + i
            rng = random.Random(seed)
            forms, refs = SCENARIOS[name](rng)
            xs = [rng.randint(0, 9) for _ in range(len(forms["M"].cases))]
            pid = "%s_%03d" % (name, i)
            pdir = os.path.join(out, pid)
            os.makedirs(pdir, exist_ok=True)
            meta = {"id": pid, "scenario": name, "seed": seed, "xs": xs, "forms": {}}
            for fname, form in forms.items():
                fd = os.path.join(pdir, fname)
                os.makedirs(fd, exist_ok=True)
                if fname == "L":
                    # the L cases use their own subset of idx; inputs are the
                    # matching xs, reference cases come from refs.
                    lxs = xs[: len(form.cases)]
                    for mname, msrc in form.modules.items():
                        open(os.path.join(fd, mname + ".slang"), "w").write(msrc)
                    open(os.path.join(fd, "main.slang"), "w").write(form.body() + host_driver(lxs))
                    open(os.path.join(fd, "main_cs.slang"), "w").write(form.body() + compute_driver(lxs))
                    # the reference for L, as an M-form program
                    lref = Form(forms["M"].decls, refs["L"])
                    open(os.path.join(fd, "ref.slang"), "w").write(lref.body() + host_driver(lxs))
                    meta["forms"][fname] = {"k": len(form.cases), "xs": lxs}
                else:
                    open(os.path.join(fd, "main.slang"), "w").write(form.body() + host_driver(xs))
                    open(os.path.join(fd, "main_cs.slang"), "w").write(form.body() + compute_driver(xs))
                    meta["forms"][fname] = {"k": len(form.cases), "xs": xs}
            json.dump(meta, open(os.path.join(pdir, "meta.json"), "w"), indent=1)
            index.append(pid)
    json.dump(index, open(os.path.join(out, "index.json"), "w"))
    print("generated %d programs in %s" % (len(index), out))


def hash_name(s):
    h = 0
    for ch in s:
        h = (h * 131 + ord(ch)) % 1000003
    return h


# --------------------------------------------------------------------------
# Running
# --------------------------------------------------------------------------


def run_cmd(cmd, cwd=None, timeout=120, env=None):
    e = dict(os.environ)
    if env:
        e.update(env)
    try:
        p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout, env=e)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        return "timeout", "", ""


def classify_err(rc_, out, err):
    if rc_ == "timeout":
        return "TIMEOUT"
    text = out + err
    import re
    if "Assertion" in text or "assert" in text.lower() and "failure" in text.lower():
        m = re.search(r"(assert[^\n]{0,160})", text, re.I)
        return "ASSERT " + (m.group(1) if m else "")
    m = re.search(r"error\[(E\d+)\]: ([^\n]*)", text)
    if m:
        return "%s %s" % (m.group(1), m.group(2)[:140])
    m = re.search(r"(error[^\n]{0,160})", text)
    if m:
        return m.group(1)
    if isinstance(rc_, int) and rc_ < 0:
        return "SIGNAL %d" % -rc_
    return "rc=%s" % rc_


def parse_ints(s):
    vals = []
    for line in s.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            vals.append(int(line))
        except ValueError:
            return None
    return vals


def run_exe(slangc, repo, src, workdir, tag, extra=None, timeout=120):
    exe = os.path.join(workdir, tag + ".exe")
    cmd = [slangc] + (src if isinstance(src, list) else [src]) + ["-target", "exe", "-o", exe,
                                                                  "-Xgenericcpp", "-I" + os.path.join(repo, "include")]
    if extra:
        cmd += extra
    rc_, out, err = run_cmd(cmd, cwd=workdir, timeout=timeout)
    if rc_ != 0 or not os.path.exists(exe):
        return {"status": "compile-fail", "why": classify_err(rc_, out, err), "log": (out + err)[-3000:]}
    rc_, out, err = run_cmd([exe], cwd=workdir, timeout=30, env={"DYLD_LIBRARY_PATH": os.path.join(repo, "build/Debug/lib")})
    if rc_ != 0:
        return {"status": "run-fail", "why": classify_err(rc_, out, err), "log": (out + err)[-2000:]}
    return {"status": "ok", "vals": parse_ints(out)}


def run_slangi(slangi, src, workdir, timeout=60):
    rc_, out, err = run_cmd([slangi, src], cwd=workdir, timeout=timeout)
    vals = parse_ints(out)
    if rc_ != 0 or vals is None or "error" in err:
        return {"status": "fail", "why": classify_err(rc_, out, err), "log": (out + err)[-3000:]}
    return {"status": "ok", "vals": vals}


CC_TARGETS = [
    ("spirv", ["-target", "spirv", "-o", "{o}.spv"]),
    ("hlsl", ["-target", "hlsl", "-o", "{o}.hlsl"]),
    ("metal", ["-target", "metal", "-o", "{o}.metal"]),
    ("wgsl", ["-target", "wgsl", "-o", "{o}.wgsl"]),
]


def run_cc(slangc, srcs, workdir, tag, timeout=120):
    res = {}
    for name, args in CC_TARGETS:
        o = os.path.join(workdir, "%s_%s" % (tag, name))
        cmd = [slangc] + srcs + ["-entry", "computeMain", "-stage", "compute"] + [a.format(o=o) for a in args]
        rc_, out, err = run_cmd(cmd, cwd=workdir, timeout=timeout, env={"SLANG_RUN_SPIRV_VALIDATION": "1"})
        if rc_ == 0 and "error" not in (out + err).lower():
            res[name] = {"status": "ok"}
        else:
            res[name] = {"status": "fail", "why": classify_err(rc_, out, err), "log": (out + err)[-3000:]}
    return res


def precompile_L(slangc, fd, timeout=120):
    """Compile common, lib and main of an L form to .slang-module files."""
    logs = []
    for m in ["common", "lib", "main", "main_cs"]:
        rc_, out, err = run_cmd([slangc, m + ".slang", "-I", fd, "-o", m + ".slang-module"], cwd=fd, timeout=timeout)
        if rc_ != 0:
            return False, "%s: %s" % (m, classify_err(rc_, out, err)), out + err
    return True, "", ""


def run_program(pdir, args):
    meta = json.load(open(os.path.join(pdir, "meta.json")))
    slangc = os.path.join(args.repo, "build/Debug/bin/slangc")
    slangi = os.path.join(args.repo, "build/Debug/bin/slangi")
    runners = args.runners.split(",")
    results = {}
    for fname in meta["forms"]:
        fd = os.path.join(pdir, fname)
        r = {}
        if fname == "L":
            ok, why, log = precompile_L(slangc, fd)
            if not ok:
                r["precompile"] = {"status": "fail", "why": why, "log": log[-3000:]}
            else:
                if "exe" in runners:
                    r["exe"] = run_exe(slangc, args.repo, ["lib.slang-module", "main.slang-module"], fd, "L")
                    r["ref"] = run_exe(slangc, args.repo, "ref.slang", fd, "ref")
                if "cc" in runners:
                    r["cc"] = run_cc(slangc, ["lib.slang-module", "main_cs.slang-module"], fd, "L")
        else:
            if "exe" in runners:
                r["exe"] = run_exe(slangc, args.repo, "main.slang", fd, fname)
            if "slangi" in runners:
                r["slangi"] = run_slangi(slangi, "main.slang", fd)
            if "cc" in runners:
                r["cc"] = run_cc(slangc, ["main_cs.slang"], fd, fname)
        results[fname] = r
    json.dump(results, open(os.path.join(pdir, "results.json"), "w"), indent=1)
    return meta["id"]


def run(args):
    args.out = os.path.abspath(args.out)
    index = json.load(open(os.path.join(args.out, "index.json")))
    if args.only:
        index = [p for p in index if any(p.startswith(o) for o in args.only.split(","))]
    with ThreadPoolExecutor(max_workers=args.jobs) as ex:
        for pid in ex.map(lambda p: run_program(os.path.join(args.out, p), args), index):
            print("done", pid, flush=True)


# --------------------------------------------------------------------------
# slang-test pass: write per-target compute tests with the reference values
# --------------------------------------------------------------------------


def st(args):
    index = json.load(open(os.path.join(args.out, "index.json")))
    tdir = os.path.join(args.repo, "tests", "lean-verify-generics")
    if os.path.exists(tdir):
        shutil.rmtree(tdir)
    os.makedirs(tdir)
    written = {}
    for pid in index:
        pdir = os.path.join(args.out, pid)
        meta = json.load(open(os.path.join(pdir, "meta.json")))
        res = json.load(open(os.path.join(pdir, "results.json")))
        ref = res.get("M", {}).get("exe", {})
        if ref.get("status") != "ok":
            continue
        for fname in meta["forms"]:
            if fname == "L":
                # Link-time form: the test imports the module that holds the `export`
                # definitions, so slang-test links the `extern` declarations against them
                # (from source; the precompiled-module path is covered by `run`).
                ldir = os.path.join(pdir, "L")
                src = open(os.path.join(ldir, "main_cs.slang")).read()
                body = "import lib;\n" + src[: src.index("//TEST_INPUT")]
                k = meta["forms"]["L"]["k"]
                lref = res.get("L", {}).get("ref", {})
                if lref.get("status") != "ok":
                    continue
                sub_ = os.path.join(tdir, pid + "_L")
                os.makedirs(sub_, exist_ok=True)
                for mod in os.listdir(ldir):
                    if mod.endswith(".slang") and mod not in ("main.slang", "main_cs.slang", "ref.slang"):
                        shutil.copy(os.path.join(ldir, mod), os.path.join(sub_, mod))
                for tgt in args.targets.split(","):
                    name = "%s_L/%s_L_%s.slang" % (pid, pid, tgt)
                    text = body + compute_driver(meta["forms"]["L"]["xs"], tgt, lref["vals"][:k])
                    open(os.path.join(tdir, name), "w").write(text)
                    written[name] = (pid, fname, tgt)
                continue
            src = open(os.path.join(pdir, fname, "main_cs.slang")).read()
            body = src[: src.index("//TEST_INPUT")]
            for tgt in args.targets.split(","):
                name = "%s_%s_%s.slang" % (pid, fname, tgt)
                text = body + compute_driver(meta["xs"], tgt, ref["vals"])
                open(os.path.join(tdir, name), "w").write(text)
                written[name] = (pid, fname, tgt)
    json.dump(written, open(os.path.join(args.out, "st_index.json"), "w"))
    print("wrote %d tests to %s" % (len(written), tdir))
    cmd = [os.path.join(args.repo, "build/Debug/bin/slang-test"), "tests/lean-verify-generics/",
           "-use-test-server", "-server-count", str(args.jobs)]
    rc_, out, err = run_cmd(cmd, cwd=args.repo, timeout=args.timeout)
    open(os.path.join(args.out, "st_log.txt"), "w").write(out + err)
    print("slang-test rc=%s; log in %s" % (rc_, os.path.join(args.out, "st_log.txt")))
    if not args.keep:
        shutil.rmtree(tdir)


# --------------------------------------------------------------------------
# Report
# --------------------------------------------------------------------------


def report(args):
    index = json.load(open(os.path.join(args.out, "index.json")))
    from collections import Counter, defaultdict
    sig = Counter()
    examples = defaultdict(list)
    tot_forms = 0
    agree = 0
    disagree = 0
    for pid in index:
        pdir = os.path.join(args.out, pid)
        if not os.path.exists(os.path.join(pdir, "results.json")):
            continue
        meta = json.load(open(os.path.join(pdir, "meta.json")))
        res = json.load(open(os.path.join(pdir, "results.json")))
        ref = res.get("M", {}).get("exe", {})
        refv = ref.get("vals") if ref.get("status") == "ok" else None
        if refv is None:
            sig["M exe not ok: " + ref.get("why", "?")] += 1
            examples["M exe not ok: " + ref.get("why", "?")].append(pid)
        for fname, r in res.items():
            for runner, rr in r.items():
                if runner == "cc":
                    for tgt, t in rr.items():
                        tot_forms += 1
                        if t["status"] == "ok":
                            agree += 1
                        else:
                            k = "%s %s cc-%s: %s" % (meta["scenario"], fname, tgt, t["why"])
                            sig[k] += 1
                            examples[k].append(pid)
                            disagree += 1
                    continue
                if runner == "ref":
                    continue
                tot_forms += 1
                want = refv
                if fname == "L":
                    want = r.get("ref", {}).get("vals")
                if rr.get("status") != "ok":
                    k = "%s %s %s: %s %s" % (meta["scenario"], fname, runner, rr.get("status"), rr.get("why", ""))
                    sig[k] += 1
                    examples[k].append(pid)
                    disagree += 1
                elif want is not None and rr["vals"] != want:
                    k = "%s %s %s: WRONG VALUES" % (meta["scenario"], fname, runner)
                    sig[k] += 1
                    examples[k].append("%s got %s want %s" % (pid, rr["vals"], want))
                    disagree += 1
                else:
                    agree += 1
    print("programs: %d, form-runs: %d, agree: %d, not-agree: %d" % (len(index), tot_forms, agree, disagree))
    for k, v in sig.most_common():
        print("%5d  %s" % (v, k))
        for e in examples[k][:2]:
            print("         e.g. %s" % e)


# --------------------------------------------------------------------------
# Oracle mode: random programs of the Lean calculus (Slang/Generics/Core.lean),
# written both as oracle input and as Slang; the compiler's output is compared
# with evalS (substitution / spec) and evalD (dictionary passing).
# --------------------------------------------------------------------------


class Calc:
    def __init__(self, rng, shadow_p):
        self.rng = rng
        self.NI = rng.randint(1, 2)
        self.NT = rng.randint(1, 3)
        self.NM = 5
        self.reqs = []      # (i, m)
        self.dflts = {}     # (i, m) -> expr
        self.mems = {}      # (c, m) -> (expr, in_ext)
        self.confs = []     # (c, i)
        self.gexts = {}     # (i, m) -> expr
        self.gfuns = []     # (i, level, expr)
        r = rng
        names = list(range(self.NM))
        r.shuffle(names)
        # requirement names are unique across interfaces
        pos = 0
        for i in range(self.NI):
            k = r.randint(1, 2)
            for m in names[pos:pos + k]:
                self.reqs.append((i, m))
            pos += k
        self.free = names[pos:]   # names usable by plain members / gext members
        for c in range(self.NT):
            for i in range(self.NI):
                if r.random() < 0.7:
                    self.confs.append((c, i))
        # generic extensions on names not used by requirements
        self.gext_names = []
        for m in self.free:
            if r.random() < 0.4:
                i = r.randrange(self.NI)
                self.gexts[(i, m)] = None
                self.gext_names.append(m)
        self.shadow = False
        # defaults, member bodies decided after the name sets
        for (i, m) in self.reqs:
            if r.random() < 0.5:
                self.dflts[(i, m)] = None
        for c in range(self.NT):
            for (i, m) in self.reqs:
                if (c, i) in self.confs:
                    if (i, m) not in self.dflts or r.random() < 0.4:
                        self.mems[(c, m)] = (None, r.random() < 0.4)
            for m in self.free:
                if m in self.gext_names:
                    # shadowing a generic-extension member: violates gextFresh
                    if r.random() < shadow_p and any((c, gi) in self.confs for (gi, gm) in self.gexts if gm == m):
                        self.mems[(c, m)] = (None, r.random() < 0.4)
                        self.shadow = True
                elif r.random() < 0.4:
                    self.mems[(c, m)] = (None, r.random() < 0.4)
        for k in range(r.randint(0, 2)):
            i = r.randrange(self.NI)
            level = r.randint(1, self.NM)
            self.gfuns.append((i, level, None))
        # bodies
        for key in list(self.dflts):
            i, m = key
            self.dflts[key] = self.expr_generic(i, m, 2)
        for key in list(self.gexts):
            i, m = key
            self.gexts[key] = self.expr_generic(i, m, 2)
        for k, (i, level, _) in enumerate(self.gfuns):
            self.gfuns[k] = (i, level, self.expr_generic(i, level, 2, gfun_index=k))
        for key in list(self.mems):
            c, m = key
            self.mems[key] = (self.expr_concrete(c, m, 2), self.mems[key][1])

    # names visible on a type parameter constrained by i, below a level
    def generic_names(self, i, below):
        ns = [m for (ii, m) in self.reqs if ii == i and m < below]
        ns += [m for (ii, m) in self.gexts if ii == i and m < below]
        return ns

    def concrete_names(self, c, below):
        ns = set()
        for (cc, m) in self.mems:
            if cc == c and m < below:
                ns.add(m)
        for (i, m) in self.gexts:
            if (c, i) in self.confs and m < below:
                ns.add(m)
        for (i, m) in self.dflts:
            if (c, i) in self.confs and m < below:
                ns.add(m)
        return sorted(ns)

    def callable_gfuns(self, below, constraint=None, ctype=None, before=None):
        out = []
        for k, (i, level, _) in enumerate(self.gfuns):
            if level > below:
                continue
            if before is not None and k >= before:
                continue
            if constraint is not None and i != constraint:
                continue
            if ctype is not None and (ctype, i) not in self.confs:
                continue
            out.append(k)
        return out

    def leaf(self):
        r = self.rng
        return ("arg",) if r.random() < 0.6 else ("lit", r.randint(0, 5))

    def expr_common(self, depth, below, self_names, self_gfuns, before=None):
        r = self.rng
        if depth == 0:
            return self.leaf()
        choices = ["leaf", "add", "mul"]
        if self_names:
            choices += ["self", "self"]
        if self_gfuns:
            choices += ["gen"]
        ons = [(c, m) for c in range(self.NT) for m in self.concrete_names(c, below)]
        if ons:
            choices.append("on")
        gats = [(k, c) for c in range(self.NT) for k in self.callable_gfuns(below, ctype=c, before=before)]
        if gats:
            choices.append("genAt")
        ch = r.choice(choices)
        sub = lambda: self.expr_common(depth - 1, below, self_names, self_gfuns, before)
        if ch == "leaf":
            return self.leaf()
        if ch in ("add", "mul"):
            return (ch, sub(), sub())
        if ch == "self":
            return ("self", r.choice(self_names), sub())
        if ch == "gen":
            return ("gen", r.choice(self_gfuns), sub())
        if ch == "on":
            c, m = r.choice(ons)
            return ("on", c, m, sub())
        k, c = r.choice(gats)
        return ("genAt", k, c, sub())

    def expr_generic(self, i, below, depth, gfun_index=None):
        return self.expr_common(depth, below, self.generic_names(i, below),
                                self.callable_gfuns(below, constraint=i, before=gfun_index), before=gfun_index)

    def expr_concrete(self, c, below, depth):
        return self.expr_common(depth, below, self.concrete_names(c, below), self.callable_gfuns(below, ctype=c))

    def query(self, depth=3):
        # top level: only `on` and `genAt`, no receiver
        return self.expr_common(depth, self.NM + 1, [], [])

    # ---- printing
    @staticmethod
    def pre(e):
        t = e[0]
        if t == "lit":
            return "lit %d" % e[1]
        if t == "arg":
            return "arg"
        if t in ("add", "mul"):
            return "%s %s %s" % (t, Calc.pre(e[1]), Calc.pre(e[2]))
        if t == "self":
            return "self %d %s" % (e[1], Calc.pre(e[2]))
        if t == "on":
            return "on %d %d %s" % (e[1], e[2], Calc.pre(e[3]))
        if t == "gen":
            return "gen %d %s" % (e[1], Calc.pre(e[2]))
        return "genAt %d %d %s" % (e[1], e[2], Calc.pre(e[3]))

    @staticmethod
    def slang(e, recv):
        t = e[0]
        s = lambda a: Calc.slang(a, recv)
        if t == "lit":
            return str(e[1])
        if t == "arg":
            return "x"
        if t == "add":
            return "(%s + %s)" % (s(e[1]), s(e[2]))
        if t == "mul":
            return "(%s * %s)" % (s(e[1]), s(e[2]))
        if t == "self":
            return "%s.m%d(%s)" % (recv, e[1], s(e[2]))
        if t == "on":
            return "T%d().m%d(%s)" % (e[1], e[2], s(e[3]))
        if t == "gen":
            return "f%d(%s, %s)" % (e[1], recv, s(e[2]))
        return "f%d<T%d>(T%d(), %s)" % (e[1], e[2], e[2], s(e[3]))

    def oracle_text(self, pid, queries, xs):
        L = ["P %s" % pid]
        for (i, m) in self.reqs:
            L.append("R %d %d" % (i, m))
        for (i, m), e in self.dflts.items():
            L.append("D %d %d %s" % (i, m, self.pre(e)))
        for (c, m), (e, _) in self.mems.items():
            L.append("M %d %d %s" % (c, m, self.pre(e)))
        for (c, i) in self.confs:
            L.append("C %d %d" % (c, i))
        for (i, m), e in self.gexts.items():
            L.append("G %d %d %s" % (i, m, self.pre(e)))
        for (i, _, e) in self.gfuns:
            L.append("F %d %s" % (i, self.pre(e)))
        for q, x in zip(queries, xs):
            L.append("Q 0 %d %s" % (x, self.pre(q)))
        L.append("E")
        return "\n".join(L) + "\n"

    def slang_text(self, queries, xs):
        out = []
        for i in range(self.NI):
            out.append("interface I%d\n{" % i)
            for (ii, m) in self.reqs:
                if ii != i:
                    continue
                if (i, m) in self.dflts:
                    out.append("    int m%d(int x) { return %s; }" % (m, self.slang(self.dflts[(i, m)], "this")))
                else:
                    out.append("    int m%d(int x);" % m)
            out.append("}")
        # generic functions are declared before use; bodies may call lower-numbered ones
        reqset = set(self.reqs)
        for c in range(self.NT):
            bases = ["I%d" % i for (cc, i) in self.confs if cc == c]
            out.append("struct T%d%s\n{" % (c, (" : " + ", ".join(bases)) if bases else ""))
            for (cc, m), (e, in_ext) in self.mems.items():
                if cc != c or in_ext:
                    continue
                ov = any((i, m) in self.dflts and (c, i) in self.confs for (i, mm) in reqset if mm == m)
                out.append("    %sint m%d(int x) { return %s; }" % ("override " if ov else "", m, self.slang(e, "this")))
            out.append("}")
            ext = [(m, e) for (cc, m), (e, in_ext) in self.mems.items() if cc == c and in_ext]
            if ext:
                out.append("extension T%d\n{" % c)
                for m, e in ext:
                    out.append("    int m%d(int x) { return %s; }" % (m, self.slang(e, "this")))
                out.append("}")
        for (i, m), e in self.gexts.items():
            out.append("extension<T : I%d> T\n{\n    int m%d(int x) { return %s; }\n}" % (i, m, self.slang(e, "this")))
        for k, (i, _, e) in enumerate(self.gfuns):
            out.append("int f%d<T : I%d>(T t, int x) { return %s; }" % (k, i, self.slang(e, "t")))
        decls = "\n".join(o for o in out if o is not None) + "\n"
        cases = [self.slang(q, "BAD") for q in queries]
        return Form(decls, cases).body() + host_driver(xs)


class XCalc:
    """Random programs of the extended calculus (`Slang.Generics.Ext`): an interface
    hierarchy with diamonds, an associated type with a constraint, `where` clauses with
    several constraints, generic calls that pass a type parameter to a function constrained
    by an ancestor interface, generic extensions, and a conformance supplied by a generic
    extension `extension<T : Ij> T : IG`.  All members are `static`, so a receiver is a type
    (`This`, `T`, `Tc`), exactly as in the calculus."""

    NM = 9

    def __init__(self, rng, shadow_p):
        r = self.rng = rng
        self.NI = r.randint(2, 5)
        self.parents = {i: sorted(r.sample(range(i), min(i, r.choice([0, 1, 1, 2])))) for i in range(self.NI)}
        self.anc = {}
        for i in range(self.NI):
            a = set()
            for p_ in self.parents[i]:
                a.add(p_)
                a |= self.anc[p_]
            self.anc[i] = a
        names = list(range(self.NM))
        r.shuffle(names)
        pos = 0
        self.reqs = []
        for i in range(self.NI):
            k = r.randint(0, 2)
            for m in names[pos:pos + k]:
                self.reqs.append((i, m))
            pos += k
        # conformance supplied by a generic extension: interface G = NI
        self.G = None
        self.gconf_from = None
        if r.random() < 0.5 and pos < self.NM - 2:
            self.G = self.NI
            self.gconf_from = r.randrange(self.NI)
            self.anc[self.G] = set()
            for m in names[pos:pos + r.randint(1, 2)]:
                self.reqs.append((self.G, m))
                pos += 1
        self.free = names[pos:]
        self.NT = r.randint(1, 3)
        self.declared = {c: sorted(r.sample(range(self.NI), r.randint(0, min(2, self.NI)))) for c in range(self.NT)}
        self.confs = {}
        for c in range(self.NT):
            cs = set()
            for i in self.declared[c]:
                cs.add(i)
                cs |= self.anc[i]
            if self.G is not None and self.gconf_from in cs:
                cs.add(self.G)
            self.confs[c] = cs
        # associated type t0 on interface `assoc_on`, constrained by `assoc_to`
        self.assoc = None
        self.atys = {}
        if r.random() < 0.5 and self.NI >= 2:
            a = r.randrange(self.NI)
            j = r.choice([k for k in range(self.NI) if k != a])
            targets = [c for c in range(self.NT) if j in self.confs[c]]
            if targets:
                self.assoc = (a, 0, j)
                for c in range(self.NT):
                    if self.sees_c(c, a):
                        self.atys[c] = r.choice(targets)
        self.dflts = {}
        for (i, m) in self.reqs:
            if i != self.G and r.random() < 0.5:
                self.dflts[(i, m)] = None
        self.gexts = {}
        self.gext_names = []
        for m in self.free:
            if r.random() < 0.4:
                self.gexts[(r.randrange(self.NI), m)] = None
                self.gext_names.append(m)
        if self.G is not None:
            for (i, m) in self.reqs:
                if i == self.G:
                    self.gexts[(self.gconf_from, m)] = None
        self.mems = {}
        self.shadow = False
        for c in range(self.NT):
            for (i, m) in self.reqs:
                if i != self.G and i in self.confs[c]:
                    if (i, m) not in self.dflts or r.random() < 0.4:
                        self.mems[(c, m)] = (None, r.random() < 0.3)
            for m in self.free:
                if m in self.gext_names:
                    gi = [g for (g, gm) in self.gexts if gm == m][0]
                    if r.random() < shadow_p and gi in self.confs[c]:
                        self.mems[(c, m)] = (None, r.random() < 0.3)
                        self.shadow = True
                elif r.random() < 0.4:
                    self.mems[(c, m)] = (None, r.random() < 0.3)
        self.gfuns = []
        ifaces = list(range(self.NI)) + ([self.G] if self.G is not None else [])
        for k in range(r.randint(1, 3)):
            cs = sorted(r.sample(ifaces, r.choice([1, 1, 2])))
            self.gfuns.append((cs, r.randint(1, self.NM), None))
        for key in list(self.dflts):
            i, m = key
            self.dflts[key] = self.expr_generic([i], m, 2)
        for key in list(self.gexts):
            i, m = key
            self.gexts[key] = self.expr_generic([i], m, 2)
        for k, (cs, level, _) in enumerate(self.gfuns):
            self.gfuns[k] = (cs, level, self.expr_generic(cs, level, 2, gfun_index=k))
        for key in list(self.mems):
            c, m = key
            self.mems[key] = (self.expr_concrete(c, m, 2), self.mems[key][1])

    def ancs(self, i):
        return {i} | self.anc[i]

    def sees(self, cs, k):
        return any(k in self.ancs(i) for i in cs)

    def sees_c(self, c, k):
        return k in self.confs[c]

    def generic_names(self, cs, below):
        ns = {m for (i, m) in self.reqs if self.sees(cs, i) and m < below}
        ns |= {m for (i, m) in self.gexts if self.sees(cs, i) and m < below}
        return sorted(ns)

    def concrete_names(self, c, below):
        ns = {m for (cc, m) in self.mems if cc == c and m < below}
        ns |= {m for (i, m) in self.gexts if i in self.confs[c] and m < below}
        ns |= {m for (i, m) in self.dflts if i in self.confs[c] and m < below}
        return sorted(ns)

    def gfuns_ok(self, below, cs=None, ctype=None, before=None):
        out = []
        for k, (fcs, level, _) in enumerate(self.gfuns):
            if level > below or (before is not None and k >= before):
                continue
            if cs is not None and not all(self.sees(cs, i) for i in fcs):
                continue
            if ctype is not None and not all(i in self.confs[ctype] for i in fcs):
                continue
            out.append(k)
        return out

    def leaf(self):
        r = self.rng
        return ("arg",) if r.random() < 0.6 else ("lit", r.randint(0, 5))

    def expr(self, depth, below, self_names, self_gfuns, assoc_names, before=None):
        r = self.rng
        if depth == 0:
            return self.leaf()
        ch = ["leaf", "add", "mul"]
        if self_names:
            ch += ["self", "self"]
        if self_gfuns:
            ch += ["gen", "gen"]
        if assoc_names:
            ch += ["assoc", "assoc"]
        ons = [(c, m) for c in range(self.NT) for m in self.concrete_names(c, below)]
        if ons:
            ch.append("on")
        gats = [(k, c) for c in range(self.NT) for k in self.gfuns_ok(below, ctype=c, before=before)]
        if gats:
            ch.append("genAt")
        t = r.choice(ch)
        sub = lambda: self.expr(depth - 1, below, self_names, self_gfuns, assoc_names, before)
        if t == "leaf":
            return self.leaf()
        if t in ("add", "mul"):
            return (t, sub(), sub())
        if t == "self":
            return ("self", r.choice(self_names), sub())
        if t == "gen":
            return ("gen", r.choice(self_gfuns), sub())
        if t == "assoc":
            return ("assoc", 0, r.choice(assoc_names), sub())
        if t == "on":
            c, m = r.choice(ons)
            return ("on", c, m, sub())
        k, c = r.choice(gats)
        return ("genAt", k, c, sub())

    def expr_generic(self, cs, below, depth, gfun_index=None):
        an = []
        if self.assoc and self.sees(cs, self.assoc[0]):
            an = self.generic_names([self.assoc[2]], below)
        return self.expr(depth, below, self.generic_names(cs, below),
                         self.gfuns_ok(below, cs=cs, before=gfun_index), an, before=gfun_index)

    def expr_concrete(self, c, below, depth):
        an = []
        if c in self.atys:
            an = self.concrete_names(self.atys[c], below)
        return self.expr(depth, below, self.concrete_names(c, below), self.gfuns_ok(below, ctype=c), an)

    def query(self, depth=3):
        return self.expr(depth, self.NM + 1, [], [], [])

    @staticmethod
    def pre(e):
        t = e[0]
        P = XCalc.pre
        if t == "lit":
            return "lit %d" % e[1]
        if t == "arg":
            return "arg"
        if t in ("add", "mul"):
            return "%s %s %s" % (t, P(e[1]), P(e[2]))
        if t == "self":
            return "self %d %s" % (e[1], P(e[2]))
        if t == "on":
            return "on %d %d %s" % (e[1], e[2], P(e[3]))
        if t == "assoc":
            return "assoc %d %d %s" % (e[1], e[2], P(e[3]))
        if t == "gen":
            return "gen %d %s" % (e[1], P(e[2]))
        return "genAt %d %d %s" % (e[1], e[2], P(e[3]))

    @staticmethod
    def slang(e, recv):
        t = e[0]
        s = lambda a: XCalc.slang(a, recv)
        if t == "lit":
            return str(e[1])
        if t == "arg":
            return "x"
        if t == "add":
            return "(%s + %s)" % (s(e[1]), s(e[2]))
        if t == "mul":
            return "(%s * %s)" % (s(e[1]), s(e[2]))
        if t == "self":
            return "%s.m%d(%s)" % (recv, e[1], s(e[2]))
        if t == "on":
            return "T%d.m%d(%s)" % (e[1], e[2], s(e[3]))
        if t == "assoc":
            return "%s.A%d.m%d(%s)" % (recv, e[1], e[2], s(e[3]))
        if t == "gen":
            return "f%d<%s>(%s)" % (e[1], recv, s(e[2]))
        return "f%d<T%d>(%s)" % (e[1], e[2], s(e[3]))

    def oracle_text(self, pid, queries, xs):
        L = ["X %s" % pid]
        for i in self.anc:
            for k in sorted(self.anc[i]):
                L.append("S %d %d" % (i, k))
        for (i, m) in self.reqs:
            L.append("R %d %d" % (i, m))
        if self.assoc:
            L.append("A %d %d %d" % self.assoc)
        for c, c2 in self.atys.items():
            L.append("T %d 0 %d" % (c, c2))
        for (i, m), e in self.dflts.items():
            L.append("D %d %d %s" % (i, m, self.pre(e)))
        for (c, m), (e, _) in self.mems.items():
            L.append("M %d %d %s" % (c, m, self.pre(e)))
        for c in range(self.NT):
            for i in sorted(self.confs[c]):
                L.append("C %d %d" % (c, i))
        for (i, m), e in self.gexts.items():
            L.append("G %d %d %s" % (i, m, self.pre(e)))
        for (cs, _, e) in self.gfuns:
            L.append("W %d %s %s" % (len(cs), " ".join(map(str, cs)), self.pre(e)))
        for q, x in zip(queries, xs):
            L.append("Q 0 %d %s" % (x, self.pre(q)))
        L.append("E")
        return "\n".join(L) + "\n"

    def slang_text(self, queries, xs):
        out = []
        allI = list(range(self.NI)) + ([self.G] if self.G is not None else [])
        for i in allI:
            ps = self.parents.get(i, [])
            out.append("interface I%d%s\n{" % (i, (" : " + ", ".join("I%d" % p_ for p_ in ps)) if ps else ""))
            for (ii, m) in self.reqs:
                if ii != i:
                    continue
                if (i, m) in self.dflts:
                    out.append("    static int m%d(int x) { return %s; }" % (m, self.slang(self.dflts[(i, m)], "This")))
                else:
                    out.append("    static int m%d(int x);" % m)
            if self.assoc and self.assoc[0] == i:
                out.append("    associatedtype A0 : I%d;" % self.assoc[2])
            out.append("}")
        for c in range(self.NT):
            bases = ["I%d" % i for i in self.declared[c]]
            out.append("struct T%d%s\n{" % (c, (" : " + ", ".join(bases)) if bases else ""))
            if c in self.atys:
                out.append("    typealias A0 = T%d;" % self.atys[c])
            for (cc, m), (e, in_ext) in self.mems.items():
                if cc != c or in_ext:
                    continue
                ov = any((i, m) in self.dflts and i in self.confs[c] for (i, mm) in self.reqs if mm == m)
                out.append("    %sstatic int m%d(int x) { return %s; }" % ("override " if ov else "", m, self.slang(e, "T%d" % c)))
            out.append("}")
            ext = [(m, e) for (cc, m), (e, in_ext) in self.mems.items() if cc == c and in_ext]
            if ext:
                out.append("extension T%d\n{" % c)
                for m, e in ext:
                    out.append("    static int m%d(int x) { return %s; }" % (m, self.slang(e, "T%d" % c)))
                out.append("}")
        greq = {m for (i, m) in self.reqs if i == self.G}
        for (i, m), e in self.gexts.items():
            if m in greq:
                continue
            out.append("extension<T : I%d> T\n{\n    static int m%d(int x) { return %s; }\n}" % (i, m, self.slang(e, "T")))
        if self.G is not None:
            out.append("extension<T : I%d> T : I%d\n{" % (self.gconf_from, self.G))
            for (i, m), e in self.gexts.items():
                if m in greq:
                    out.append("    static int m%d(int x) { return %s; }" % (m, self.slang(e, "T")))
            out.append("}")
        for k, (cs, _, e) in enumerate(self.gfuns):
            out.append("int f%d<T>(int x) %s { return %s; }" % (k, " ".join("where T : I%d" % i for i in cs), self.slang(e, "T")))
        decls = "\n".join(out) + "\n"
        cases = [self.slang(q, "BAD") for q in queries]
        return Form(decls, cases).body() + host_driver(xs)


def oracle(args):
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    slangc = os.path.join(args.repo, "build/Debug/bin/slangc")
    progs = []
    otext = ""
    for n in range(args.count):
        rng = random.Random(args.seed * 7919 + n)
        P = (XCalc if args.ext else Calc)(rng, args.shadow)
        nq = 4
        queries = [P.query() for _ in range(nq)]
        xs = [rng.randint(0, 4) for _ in range(nq)]
        pid = "o%04d" % n
        d = os.path.join(out, pid)
        os.makedirs(d, exist_ok=True)
        src = P.slang_text(queries, xs)
        open(os.path.join(d, "main.slang"), "w").write(src)
        otext += P.oracle_text(pid, queries, xs)
        progs.append(pid)
    open(os.path.join(out, "oracle_in.txt"), "w").write(otext)
    p = subprocess.run([args.oracle], input=otext, capture_output=True, text=True, timeout=600)
    open(os.path.join(out, "oracle_out.txt"), "w").write(p.stdout)
    pred = {}
    for line in p.stdout.splitlines():
        pid, q, s_, d_, w = line.split()
        pred.setdefault(pid, []).append((s_[2:], d_[2:], w[3:]))

    def one(pid):
        d = os.path.join(out, pid)
        return pid, run_exe(slangc, args.repo, "main.slang", d, "p")

    from collections import Counter
    tally = Counter()
    rows = []
    with ThreadPoolExecutor(max_workers=args.jobs) as ex:
        for pid, r in ex.map(one, progs):
            pr = pred[pid]
            wf = pr[0][2]
            if r["status"] != "ok":
                tally[("compile/run fail", wf, r.get("why", "")[:90])] += 1
                rows.append((pid, wf, "FAIL", r.get("why", "")))
                continue
            for q, (sv, dv, _) in enumerate(pr):
                got = str(r["vals"][q]) if r["vals"] and q < len(r["vals"]) else "?"
                big = [v for v in (sv, dv) if v != "none" and abs(int(v)) >= 2 ** 31]
                if big:
                    tally[("excluded: model value outside int32",)] += 1
                    continue
                key = ("wf" if wf == "ok" else "notwf:" + wf,
                       "S==D" if sv == dv else "S!=D",
                       "compiler==D" if got == dv else ("compiler==S" if got == sv else "compiler==neither"))
                tally[key] += 1
                if got != dv or (wf == "ok" and sv != dv):
                    rows.append((pid, wf, q, "S=%s D=%s compiler=%s" % (sv, dv, got)))
    json.dump(rows, open(os.path.join(out, "oracle_rows.json"), "w"), indent=1)
    print("programs: %d" % len(progs))
    for k, v in sorted(tally.items(), key=lambda kv: -kv[1]):
        print("%6d  %s" % (v, " | ".join(str(x) for x in k)))
    for row in rows[:20]:
        print("   ", row)


def docs(args):
    """Extract fenced code blocks from markdown files and compile each one
    (`slangc block.slang -o block.slang-module`, front end and IR only).  Blocks
    in a C++ host-API or shell fence are skipped.  Results go to docs.json."""
    import re
    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    slangc = os.path.join(args.repo, "build/Debug/bin/slangc")
    res = []
    for md in args.files:
        text = open(md).read()
        base = os.path.splitext(os.path.basename(md))[0]
        for k, m in enumerate(re.finditer(r"^(`{3,4})([A-Za-z+#]*)\n(.*?)^\1\s*$", text, re.S | re.M)):
            lang, body = m.group(2).lower(), m.group(3)
            line = text[: m.start()].count("\n") + 1
            if lang in ("c++", "cpp") and ("ComPtr" in body or "slang::" in body or "SlangResult" in body
                                              or "template<" in body or "#include" in body):
                continue
            if lang in ("", "bash", "sh", "shell", "cmake", "json") and not any(
                    kw in body for kw in ("interface", "struct", "void ", "int ")):
                continue
            name = "%s_L%d" % (base, line)
            f = os.path.join(out, name + ".slang")
            open(f, "w").write(body)
            rc_, o, e = run_cmd([slangc, f, "-o", os.path.join(out, name + ".slang-module")], cwd=out, timeout=60)
            diag = [l for l in (o + e).splitlines() if re.search(r"(error|warning)\[", l)]
            res.append({"file": md, "line": line, "lang": lang, "name": name, "rc": rc_, "diag": diag})
            status = "ok" if rc_ == 0 and not any("error" in d for d in diag) else "FAIL"
            print("%-5s %s:%d %s" % (status, os.path.basename(md), line, "; ".join(diag[:3])[:200]))
    json.dump(res, open(os.path.join(out, "docs.json"), "w"), indent=1)


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd")
    dc = sub.add_parser("docs")
    dc.add_argument("--out", required=True)
    dc.add_argument("--repo", default=REPO_DEFAULT)
    dc.add_argument("files", nargs="+")
    oc = sub.add_parser("oracle")
    oc.add_argument("--out", required=True)
    oc.add_argument("--repo", default=REPO_DEFAULT)
    oc.add_argument("--oracle", default=os.path.join(REPO_DEFAULT, "formal/.lake/build/bin/generics-oracle"))
    oc.add_argument("--count", type=int, default=50)
    oc.add_argument("--seed", type=int, default=1)
    oc.add_argument("--shadow", type=float, default=0.3)
    oc.add_argument("--jobs", type=int, default=4)
    oc.add_argument("--ext", action="store_true",
                    help="generate programs of the extended calculus (inheritance, associated types, where clauses)")
    g = sub.add_parser("gen")
    g.add_argument("--out", required=True)
    g.add_argument("--seed", type=int, default=1)
    g.add_argument("--per-scenario", type=int, default=3)
    g.add_argument("--scenarios", default="")
    r = sub.add_parser("run")
    r.add_argument("--out", required=True)
    r.add_argument("--repo", default=REPO_DEFAULT)
    r.add_argument("--runners", default="exe,slangi,cc")
    r.add_argument("--jobs", type=int, default=4)
    r.add_argument("--only", default="")
    s = sub.add_parser("st")
    s.add_argument("--out", required=True)
    s.add_argument("--repo", default=REPO_DEFAULT)
    s.add_argument("--targets", default="cpu,llvm,vk")
    s.add_argument("--jobs", type=int, default=4)
    s.add_argument("--timeout", type=int, default=3600)
    s.add_argument("--keep", action="store_true")
    p = sub.add_parser("report")
    p.add_argument("--out", required=True)
    a = ap.parse_args()
    {"gen": gen, "run": run, "st": st, "report": report, "oracle": oracle, "docs": docs}[a.cmd](a)


if __name__ == "__main__":
    main()

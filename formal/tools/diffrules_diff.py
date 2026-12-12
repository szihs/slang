#!/usr/bin/env python3
"""Differential harness for the derivatives of Slang's built-in functions.

  gen    DIR [--types float,double,half] [--only NAMES]   write the programs and the cases
  run    DIR [--jobs 3] [--runners LIST]                   run every runner, store DIR/results.json
  report DIR [--json OUT] [--verbose]                      compare and classify every value

For every built-in with a derivative in source/slang/diff.meta.slang (and the operators), every
overload shape (scalar, vector, matrix), every element type (float, double, half), ordinary and
special points, the program computes through a `[Differentiable]` wrapper `w`:

  the primal w(x); fwd_diff(w)(x, dx) (primal and tangent); bwd_diff(w)(x, dOut) (one adjoint per
  input, and the primal left in each pair); w(x + h dx) and w(x - h dx) (central difference);
  for unary built-ins also fwd_diff(fwd_diff(w)) (second derivative), a chained form
  2 * B(x / 2), and direct calls fwd_diff(B), bwd_diff(B) without a wrapper.

Each value is compared with
  (a) the Lean oracle `diffrules-oracle` (formal/DiffRulesOracle.lean): exact rule values for the
      exact built-ins (class `exact`);
  (b) the closed-form derivative in Python `math` (class `closed`, relative tolerance per type);
  (c) the central finite difference of the primal on the same runner (class `fd`, loose);
  (d) the adjoint identity  <dOut, fwd(dx)> = <bwd(dOut), dx>  on the same runner (class `adj`);
  (e) the other runners (class `runners`), and the scalar overload at the same point (`shape`).

Program forms (files in DIR):
  NAME.exe.slang    slangc -target exe          literal inputs, printf("%d %.9g")
  NAME.main.slang   slangi                      literal inputs, no NaN/inf points
  NAME.comp.slang   compute shader, inputs read from a buffer: slang-test cpu/llvm/vk, Metal
                    (mtlrun), compile-only hlsl+dxc, glsl+glslangValidator, wgsl, metal,
                    spirv (SLANG_RUN_SPIRV_VALIDATION=1)
  NAME.compc.slang  compute shader, literal inputs: slang-test cpu/llvm/vk
  NAME.json         the cases and their output slots
"""
import argparse, glob, json, math, os, re, shutil, struct, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
from fractions import Fraction as Fr

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
BIN = os.path.join(REPO, 'build', 'Debug', 'bin')
LIB = os.path.join(REPO, 'build', 'Debug', 'lib')
ORACLE = os.path.join(REPO, 'formal', '.lake', 'build', 'bin', 'diffrules-oracle')
TESTDIR = os.path.join(REPO, 'tests', 'lean-verify-diffrules')
SCRATCH = os.path.join(os.environ.get('LEAN_VERIFY_SCRATCH', '/tmp/lean-verify'), 'diffrules')
MTLRUN = os.path.join(SCRATCH, 'mtlrun')
TIMEOUT = '/opt/homebrew/bin/timeout'
ST_TARGETS = ('cpu', 'llvm', 'vk')
NAN = float('nan')
INF = float('inf')

# ============================================================== numbers


def q(v, t):
    """Round a Python float to the element type t."""
    if v != v or v in (INF, -INF):
        return v
    if t == 'float':
        try:
            return struct.unpack('<f', struct.pack('<f', v))[0]
        except OverflowError:
            return INF if v > 0 else -INF
    if t == 'half':
        try:
            return struct.unpack('<e', struct.pack('<e', v))[0]
        except OverflowError:
            return INF if v > 0 else -INF
    return v


def f32bits(v):
    return struct.unpack('<I', struct.pack('<f', v))[0]


def bits2f(u):
    return struct.unpack('<f', struct.pack('<I', u & 0xffffffff))[0]


def lit(v, t):
    """A Slang expression of type t for a value exactly representable as float."""
    if v != v:
        return 'asfloat(0x7fc00000u)' if t == 'float' else '%s(asfloat(0x7fc00000u))' % t
    if v in (INF, -INF):
        b = '0x7f800000u' if v > 0 else '0xff800000u'
        return 'asfloat(%s)' % b if t == 'float' else '%s(asfloat(%s))' % (t, b)
    s = '%.9g' % v
    if 'e' not in s and '.' not in s and 'n' not in s:
        s += '.0'
    return '%s(%sf)' % (t, s) if t != 'float' else '(%sf)' % s


def frac_of(v):
    return Fr(v) if v == v and v not in (INF, -INF) else None


def rstr(fr):
    return str(fr.numerator) if fr.denominator == 1 else '%d/%d' % (fr.numerator, fr.denominator)


# ============================================================== built-ins
#
# Element-wise built-ins: name -> (arity, slang expression, python primal, python partials, exact)
# The partials function returns the list of partial derivatives at a scalar point, or None where
# the mathematical derivative does not exist (kinks, outside the domain).


def sgn(x):
    return 1.0 if x > 0 else (-1.0 if x < 0 else 0.0)


def trunc(x):
    return float(math.trunc(x))


def safe(f):
    def g(*a):
        try:
            return f(*a)
        except (ValueError, ZeroDivisionError, OverflowError):
            return None
    return g


def pw(x, y):
    try:
        return math.pow(x, y)
    except ZeroDivisionError:
        return INF
    except ValueError:
        return NAN


EW = {
    # unary
    'abs': (1, 'abs({0})', lambda x: abs(x), lambda x: None if x == 0 else [sgn(x)], True),
    'saturate': (1, 'saturate({0})', lambda x: min(max(x, 0.0), 1.0),
                 lambda x: None if x in (0.0, 1.0) else [1.0 if 0 < x < 1 else 0.0], True),
    'frac': (1, 'frac({0})', lambda x: x - math.floor(x), lambda x: None if x == math.floor(x) else [1.0], True),
    'sqrt': (1, 'sqrt({0})', math.sqrt, lambda x: None if x <= 0 else [0.5 / math.sqrt(x)], False),
    'rcp': (1, 'rcp({0})', lambda x: 1.0 / x, lambda x: None if x == 0 else [-1.0 / (x * x)], False),
    'rsqrt': (1, 'rsqrt({0})', lambda x: 1.0 / math.sqrt(x), lambda x: None if x <= 0 else [-0.5 * x ** -1.5], False),
    'exp': (1, 'exp({0})', math.exp, lambda x: [math.exp(x)], False),
    'exp2': (1, 'exp2({0})', lambda x: 2.0 ** x, lambda x: [2.0 ** x * math.log(2)], False),
    'exp10': (1, 'exp10({0})', lambda x: 10.0 ** x, lambda x: [10.0 ** x * math.log(10)], False),
    'log': (1, 'log({0})', math.log, lambda x: None if x <= 0 else [1.0 / x], False),
    'log2': (1, 'log2({0})', math.log2, lambda x: None if x <= 0 else [1.0 / (x * math.log(2))], False),
    'log10': (1, 'log10({0})', math.log10, lambda x: None if x <= 0 else [1.0 / (x * math.log(10))], False),
    'sin': (1, 'sin({0})', math.sin, lambda x: [math.cos(x)], False),
    'cos': (1, 'cos({0})', math.cos, lambda x: [-math.sin(x)], False),
    'tan': (1, 'tan({0})', math.tan, lambda x: [1.0 / math.cos(x) ** 2], False),
    'asin': (1, 'asin({0})', math.asin, lambda x: None if abs(x) >= 1 else [1.0 / math.sqrt(1 - x * x)], False),
    'acos': (1, 'acos({0})', math.acos, lambda x: None if abs(x) >= 1 else [-1.0 / math.sqrt(1 - x * x)], False),
    'atan': (1, 'atan({0})', math.atan, lambda x: [1.0 / (1 + x * x)], False),
    'sinh': (1, 'sinh({0})', math.sinh, lambda x: [math.cosh(x)], False),
    'cosh': (1, 'cosh({0})', math.cosh, lambda x: [math.sinh(x)], False),
    'tanh': (1, 'tanh({0})', math.tanh, lambda x: [1.0 / math.cosh(x) ** 2], False),
    'asinh': (1, 'asinh({0})', math.asinh, lambda x: [1.0 / math.sqrt(x * x + 1)], False),
    'acosh': (1, 'acosh({0})', math.acosh, lambda x: None if x <= 1 else [1.0 / math.sqrt(x * x - 1)], False),
    'atanh': (1, 'atanh({0})', math.atanh, lambda x: None if abs(x) >= 1 else [1.0 / (1 - x * x)], False),
    'radians': (1, 'radians({0})', math.radians, lambda x: [math.pi / 180], False),
    'degrees': (1, 'degrees({0})', math.degrees, lambda x: [180 / math.pi], False),
    'neg': (1, '-{0}', lambda x: -x, lambda x: [-1.0], True),
    'cast_half': (1, 'T(half({0}))', lambda x: q(x, 'half'), lambda x: [1.0], True),
    'cast_double': (1, 'T(double({0}))', lambda x: x, lambda x: [1.0], True),
    'cast_float': (1, 'T(float({0}))', lambda x: x, lambda x: [1.0], True),
    'int_times': (1, 'T(int({0})) * {0}', lambda x: trunc(x) * x,
                  lambda x: None if x == trunc(x) else [trunc(x)], False),
    'div_const3': (1, '{0} / T(3.0f)', lambda x: x / 3.0, lambda x: [1.0 / 3.0], False),
    'div_const0': (1, '{0} / T(0.0f)', lambda x: x / 0.0 if x != 0 else NAN, lambda x: None, False),
    # binary
    'max': (2, 'max({0}, {1})', max, lambda x, y: None if x == y else ([1.0, 0.0] if x > y else [0.0, 1.0]), True),
    'min': (2, 'min({0}, {1})', min, lambda x, y: None if x == y else ([1.0, 0.0] if x < y else [0.0, 1.0]), True),
    'fmod': (2, 'fmod({0}, {1})', math.fmod,
             lambda x, y: None if y == 0 or x / y == trunc(x / y) else [1.0, -trunc(x / y)], True),
    'copysign': (2, 'copysign({0}, {1})', math.copysign,
                 lambda x, y: None if x == 0 or y == 0 else [sgn(x) * sgn(y), 0.0], True),
    'pow': (2, 'pow({0}, {1})', pw,
            lambda x, y: None if x <= 0 else [y * x ** (y - 1), x ** y * math.log(x)], False),
    'atan2': (2, 'atan2({0}, {1})', math.atan2,
              lambda y, x: None if x == 0 and y == 0 else [x / (x * x + y * y), -y / (x * x + y * y)], False),
    'add': (2, '{0} + {1}', lambda x, y: x + y, lambda x, y: [1.0, 1.0], True),
    'sub': (2, '{0} - {1}', lambda x, y: x - y, lambda x, y: [1.0, -1.0], True),
    'mul': (2, '{0} * {1}', lambda x, y: x * y, lambda x, y: [y, x], True),
    'div': (2, '{0} / {1}', lambda x, y: x / y, lambda x, y: None if y == 0 else [1.0 / y, -x / (y * y)], True),
    'addassign': (2, 'addassign({0}, {1})', lambda x, y: x + y, lambda x, y: [1.0, 1.0], True),
    'cmpsel': (2, '({0} > {1} ? {0} * {0} : {1})', lambda x, y: x * x if x > y else y,
               lambda x, y: None if x == y else ([2 * x, 0.0] if x > y else [0.0, 1.0]), False),
    # ternary
    'clamp': (3, 'clamp({0}, {1}, {2})', lambda x, a, b: min(max(x, a), b),
              lambda x, a, b: None if x in (a, b) or a > b else ([1.0, 0.0, 0.0] if a < x < b else ([0.0, 1.0, 0.0] if x < a else [0.0, 0.0, 1.0])), True),
    'lerp': (3, 'lerp({0}, {1}, {2})', lambda x, y, s: x + s * (y - x), lambda x, y, s: [1 - s, s, y - x], True),
    'mad': (3, 'mad({0}, {1}, {2})', lambda x, y, z: x * y + z, lambda x, y, z: [y, x, 1.0], True),
    'fma': (3, 'fma({0}, {1}, {2})', lambda x, y, z: x * y + z, lambda x, y, z: [y, x, 1.0], True),
    'smoothstep': (3, 'smoothstep({0}, {1}, {2})', None, None, True),
}

# Exact built-ins: the oracle has their rules.
ORACLE_EW = {'abs', 'saturate', 'frac', 'neg', 'max', 'min', 'fmod', 'copysign', 'add', 'sub', 'mul', 'div',
             'clamp', 'lerp', 'mad', 'fma', 'smoothstep', 'addassign', 'cast_half', 'cast_double', 'cast_float'}
ORACLE_NAME = {'addassign': 'add', 'cast_half': None, 'cast_double': None, 'cast_float': None}

# Points (scalar).  'o' ordinary, 's' special (kink, domain edge, NaN, inf, huge, tiny).
PTS = {
    'abs': ([-2.5, 1.5, 3.0, -0.75, 0.5], [0.0, -0.0, 1e30, -1e-30, NAN, INF]),
    'saturate': ([0.25, 0.5, -0.5, 1.5, 0.75], [0.0, 1.0, -0.0, NAN, INF, -INF]),
    'frac': ([2.25, -1.75, 0.5, 3.5, 0.125], [0.0, 1.0, -2.0, 1e20, NAN]),
    'sqrt': ([4.0, 0.25, 2.0, 9.0, 0.5], [0.0, 1e-8, 1e-12, -1.0, INF, NAN, 1e30]),
    'rcp': ([2.0, -4.0, 0.5, 0.25, -1.0], [0.0, 1e-4, -1e-3, 3e-4, 1e20, NAN]),
    'rsqrt': ([4.0, 0.25, 2.0, 1.0, 16.0], [0.0, -1.0, 1e-20, INF]),
    'exp': ([0.5, -1.0, 2.0, 0.0, 1.5], [88.0, 89.0, -100.0, NAN, -INF]),
    'exp2': ([0.5, -1.0, 2.0, 0.0, 3.0], [127.0, 128.0, -150.0, NAN]),
    'exp10': ([0.5, -1.0, 2.0, 0.0, 1.0], [38.0, 39.0, -50.0]),
    'log': ([0.5, 2.0, 10.0, 1.0, 0.125], [0.0, -1.0, 1e-30, INF, NAN]),
    'log2': ([0.5, 2.0, 8.0, 1.0, 3.0], [0.0, -1.0, 1e-30, INF]),
    'log10': ([0.5, 2.0, 100.0, 1.0, 3.0], [0.0, -1.0, 1e-30]),
    'sin': ([0.5, 1.0, -2.0, 3.0, 0.0], [1e10, NAN, INF]),
    'cos': ([0.5, 1.0, -2.0, 3.0, 0.0], [1e10, NAN, INF]),
    'tan': ([0.5, 1.0, -0.25, 0.75, 0.0], [1.5707963705062866, 1e10, NAN]),
    'asin': ([0.5, -0.25, 0.75, 0.0, 0.125], [1.0, -1.0, 1.5, 0.99999994]),
    'acos': ([0.5, -0.25, 0.75, 0.0, 0.125], [1.0, -1.0, 1.5, 0.99999994]),
    'atan': ([0.5, -1.0, 2.0, 0.0, 10.0], [1e20, -1e20, INF, NAN]),
    'sinh': ([0.5, -1.0, 2.0, 0.0, 1.5], [89.0, 100.0, NAN]),
    'cosh': ([0.5, -1.0, 2.0, 0.0, 1.5], [89.0, 100.0, NAN]),
    'tanh': ([0.5, -1.0, 2.0, 0.0, 1.5], [10.0, 50.0, 100.0, -100.0, NAN]),
    'asinh': ([0.5, -1.0, 2.0, 0.0, 10.0], [1e20, 1e30, NAN]),
    'acosh': ([1.5, 2.0, 10.0, 1.25, 3.0], [1.0, 0.5, 1e20]),
    'atanh': ([0.5, -0.25, 0.75, 0.0, 0.125], [1.0, -1.0, 1.5]),
    'radians': ([180.0, 90.0, -45.0, 0.0, 1.0], [1e38, NAN]),
    'degrees': ([1.0, 0.5, -2.0, 0.0, 3.0], [1e37, NAN]),
    'neg': ([1.0, -2.5, 0.0, 3.0, 0.5], [INF, NAN]),
    'cast_half': ([1.0, -2.5, 0.0, 3.0, 0.5], [70000.0, 1e-8, 1.0009765625]),
    'cast_double': ([1.0, -2.5, 0.0, 3.0, 0.5], [1e38]),
    'cast_float': ([1.0, -2.5, 0.0, 3.0, 0.5], [1e38]),
    'int_times': ([1.5, -2.5, 0.25, 3.75, -0.5], [2.0, 0.0, -3.0]),
    'div_const3': ([1.0, -2.5, 0.0, 3.0, 0.5], [INF]),
    'div_const0': ([1.0, -2.5, 0.5], [0.0]),
    # binary: points are pairs
    'max': ([(1.0, 2.0), (3.0, -1.0), (-0.5, -0.25), (2.5, 2.0), (0.0, 1.0)], [(2.0, 2.0), (0.0, -0.0), (NAN, 1.0), (1.0, NAN), (INF, 1.0)]),
    'min': ([(1.0, 2.0), (3.0, -1.0), (-0.5, -0.25), (2.5, 2.0), (0.0, 1.0)], [(2.0, 2.0), (0.0, -0.0), (NAN, 1.0), (1.0, NAN), (-INF, 1.0)]),
    'fmod': ([(7.0, 2.5), (5.5, 2.0), (-7.0, 2.5), (1.0, 4.0), (9.0, -2.0)], [(6.0, 2.0), (7.0, 0.0), (0.0, 3.0), (INF, 2.0), (3.0, INF), (1e30, 3.0)]),
    'copysign': ([(3.0, -1.0), (-2.0, 4.0), (5.0, 2.0), (-1.5, -0.5), (0.25, 1.0)], [(0.0, -1.0), (3.0, 0.0), (3.0, -0.0), (-3.0, 0.0), (NAN, 1.0), (2.0, NAN)]),
    'pow': ([(2.0, 3.0), (0.5, 2.0), (4.0, 0.5), (3.0, -1.0), (1.5, 2.5)],
            [(0.0, 2.0), (0.0, 0.0), (2.0, 0.0), (0.0, 1.0), (1e-7, 0.5), (5e-7, 2.0), (-2.0, 2.0), (-8.0, 1.0 / 3.0), (1.0, 1e30), (0.0, -1.0)]),
    'atan2': ([(1.0, 2.0), (-1.0, 0.5), (2.0, -3.0), (0.0, 1.0), (1.0, 0.0)], [(0.0, 0.0), (0.0, -1.0), (-0.0, -1.0), (1e-30, 1e-30), (INF, 1.0), (NAN, 1.0)]),
    'add': ([(1.0, 2.0), (-2.5, 0.5)], [(INF, -INF), (NAN, 1.0)]),
    'sub': ([(1.0, 2.0), (-2.5, 0.5)], [(INF, INF)]),
    'mul': ([(1.0, 2.0), (-2.5, 0.5), (3.0, 0.0)], [(INF, 0.0), (1e30, 1e30)]),
    'div': ([(1.0, 2.0), (-2.5, 0.5), (3.0, -4.0)], [(1.0, 0.0), (0.0, 0.0), (1e30, 1e-30)]),
    'addassign': ([(1.0, 2.0), (-2.5, 0.5)], [(INF, -INF)]),
    'cmpsel': ([(3.0, 2.0), (1.0, 2.0), (-1.5, -2.0)], [(2.0, 2.0), (NAN, 1.0)]),
    # ternary
    'clamp': ([(0.5, 0.0, 1.0), (-1.0, 0.0, 1.0), (2.0, 0.0, 1.0), (1.5, -2.0, 3.0), (-3.0, -2.0, 3.0)],
              [(0.0, 0.0, 1.0), (1.0, 0.0, 1.0), (0.0, 2.0, 1.0), (1.5, 2.0, 1.0), (3.0, 2.0, 1.0), (1.0, 1.0, 1.0), (NAN, 0.0, 1.0)]),
    'lerp': ([(1.0, 5.0, 0.25), (-2.0, 2.0, 0.5), (0.0, 1.0, 1.5), (3.0, -1.0, -0.5), (2.0, 4.0, 0.0)], [(1.0, 1.0, 0.5), (INF, 1.0, 0.0), (1e30, -1e30, 0.5)]),
    'mad': ([(1.0, 5.0, 0.25), (-2.0, 2.0, 0.5), (0.0, 1.0, 1.5), (3.0, -1.0, -0.5)], [(INF, 0.0, 1.0), (1e30, 1e30, -INF)]),
    'fma': ([(1.0, 5.0, 0.25), (-2.0, 2.0, 0.5), (0.0, 1.0, 1.5), (3.0, -1.0, -0.5)], [(INF, 0.0, 1.0)]),
    'smoothstep': ([(0.0, 4.0, 1.0), (0.0, 4.0, 3.0), (-1.0, 1.0, 0.5), (0.0, 4.0, 5.0), (0.0, 4.0, -1.0)], [(0.0, 4.0, 0.0), (0.0, 4.0, 4.0), (1.0, 1.0, 1.0), (2.0, 0.0, 1.0)]),
}

# Shapes in which each element-wise built-in has an overload (diff.meta.slang).
NO_MATRIX = {'copysign', 'cast_half', 'cast_double', 'cast_float', 'int_times', 'div_const3', 'div_const0',
             'addassign', 'cmpsel', 'smoothstep'}
NO_VECTOR = {'cmpsel', 'int_times'}


def ew_shapes(name):
    s = ['s']
    if name not in NO_VECTOR:
        s.append('v3')
    if name not in NO_MATRIX:
        s.append('m2x2')
    return s


def smooth_primal(lo, hi, x):
    t = min(max((x - lo) / (hi - lo), 0.0), 1.0)
    return t * t * (3 - 2 * t)


def smooth_partials(lo, hi, x):
    if hi == lo or x <= lo or x >= hi:
        return None if (x in (lo, hi) or hi <= lo) else [0.0, 0.0, 0.0]
    t = (x - lo) / (hi - lo)
    g = 6 * t * (1 - t)
    w = hi - lo
    return [g * (x - hi) / (w * w), g * (lo - x) / (w * w), g / w]


EW['smoothstep'] = (3, 'smoothstep({0}, {1}, {2})', smooth_primal, smooth_partials, True)

# ------------------------------------------------------------- whole-vector built-ins
#
# name -> list of (shape, argument types as (kind, size), result kind/size, slang expression,
#                  python primal (flat list -> flat list), oracle name or None)


def vlen(a):
    return math.sqrt(sum(x * x for x in a))


def p_dot(n):
    return lambda v: [sum(v[i] * v[n + i] for i in range(n))]


def p_cross(v):
    a, b = v[:3], v[3:]
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def p_mulvm(n, m):
    return lambda v: [sum(v[i] * v[n + i * m + j] for i in range(n)) for j in range(m)]


def p_mulmv(n, m):
    return lambda v: [sum(v[i * m + j] * v[n * m + j] for j in range(m)) for i in range(n)]


def p_mulmm(r, n, c):
    return lambda v: [sum(v[i * n + k] * v[r * n + k * c + j] for k in range(n)) for i in range(r) for j in range(c)]


def p_transpose(r, c):
    return lambda v: [v[i * c + j] for j in range(c) for i in range(r)]


def p_det(n):
    def det(m):
        if n == 1:
            return m[0][0]
        return sum(((-1) ** j) * m[0][j] * det_rec([row[:j] + row[j + 1:] for row in m[1:]]) for j in range(n))

    def det_rec(m):
        k = len(m)
        if k == 1:
            return m[0][0]
        return sum(((-1) ** j) * m[0][j] * det_rec([row[:j] + row[j + 1:] for row in m[1:]]) for j in range(k))
    return lambda v: [det_rec([v[i * n:(i + 1) * n] for i in range(n)])]


def p_length(n):
    return lambda v: [vlen(v[:n])]


def p_distance(n):
    return lambda v: [vlen([v[n + i] - v[i] for i in range(n)])]


def p_normalize(n):
    def f(v):
        L = vlen(v[:n])
        return [x / L if L else NAN for x in v[:n]]
    return f


def p_reflect(n):
    def f(v):
        i, nn = v[:n], v[n:2 * n]
        d = sum(a * b for a, b in zip(i, nn))
        return [i[k] - 2 * d * nn[k] for k in range(n)]
    return f


def p_refract(n):
    def f(v):
        i, nn, eta = v[:n], v[n:2 * n], v[2 * n]
        d = sum(a * b for a, b in zip(i, nn))
        k = 1 - eta * eta * (1 - d * d)
        if k < 0:
            return [0.0] * n
        return [eta * i[j] - (eta * d + math.sqrt(k)) * nn[j] for j in range(n)]
    return f


def p_lit(v):
    nl, nh, m = v
    spec = 0.0 if (nl < 0 or nh < 0) else nh ** m
    return [1.0, max(nl, 0.0), spec, 1.0]


def p_dst(v):
    a, b = v[:4], v[4:]
    return [1.0, a[1] * b[1], a[2], b[3]]


def p_sincos(v):
    return [math.sin(v[0]), math.cos(v[0])]


WHOLE = {
    'dot': [('v2', [('v', 2), ('v', 2)], ('s', 1), 'dot({0}, {1})', p_dot(2), 'dot v2'),
            ('v3', [('v', 3), ('v', 3)], ('s', 1), 'dot({0}, {1})', p_dot(3), 'dot v3'),
            ('v4', [('v', 4), ('v', 4)], ('s', 1), 'dot({0}, {1})', p_dot(4), 'dot v4')],
    'lensq': [('v3', [('v', 3)], ('s', 1), 'dot({0}, {0})', lambda v: [sum(x * x for x in v)], 'lensq v3')],
    'cross': [('v3', [('v', 3), ('v', 3)], ('v', 3), 'cross({0}, {1})', p_cross, 'cross v3')],
    'mulvm': [('2,3', [('v', 2), ('m', (2, 3))], ('v', 3), 'mul({0}, {1})', p_mulvm(2, 3), 'mulvm 2,3'),
              ('3,3', [('v', 3), ('m', (3, 3))], ('v', 3), 'mul({0}, {1})', p_mulvm(3, 3), 'mulvm 3,3')],
    'mulmv': [('2,3', [('m', (2, 3)), ('v', 3)], ('v', 2), 'mul({0}, {1})', p_mulmv(2, 3), 'mulmv 2,3'),
              ('3,3', [('m', (3, 3)), ('v', 3)], ('v', 3), 'mul({0}, {1})', p_mulmv(3, 3), 'mulmv 3,3')],
    'mulmm': [('2,3,2', [('m', (2, 3)), ('m', (3, 2))], ('m', (2, 2)), 'mul({0}, {1})', p_mulmm(2, 3, 2), 'mulmm 2,3,2'),
              ('2,2,2', [('m', (2, 2)), ('m', (2, 2))], ('m', (2, 2)), 'mul({0}, {1})', p_mulmm(2, 2, 2), 'mulmm 2,2,2')],
    'transpose': [('2,3', [('m', (2, 3))], ('m', (3, 2)), 'transpose({0})', p_transpose(2, 3), 'transpose 2,3')],
    'determinant': [('2', [('m', (2, 2))], ('s', 1), 'determinant({0})', p_det(2), 'det 2'),
                    ('3', [('m', (3, 3))], ('s', 1), 'determinant({0})', p_det(3), 'det 3'),
                    ('4', [('m', (4, 4))], ('s', 1), 'determinant({0})', p_det(4), 'det 4')],
    'reflect': [('v3', [('v', 3), ('v', 3)], ('v', 3), 'reflect({0}, {1})', p_reflect(3), 'reflect v3')],
    'dst': [('v4', [('v', 4), ('v', 4)], ('v', 4), 'dst({0}, {1})', p_dst, 'dst v4')],
    'length': [('v2', [('v', 2)], ('s', 1), 'length({0})', p_length(2), None),
               ('v3', [('v', 3)], ('s', 1), 'length({0})', p_length(3), None)],
    'distance': [('v3', [('v', 3), ('v', 3)], ('s', 1), 'distance({0}, {1})', p_distance(3), None)],
    'normalize': [('v3', [('v', 3)], ('v', 3), 'normalize({0})', p_normalize(3), None)],
    'refract': [('v3', [('v', 3), ('v', 3), ('s', 1)], ('v', 3), 'refract({0}, {1}, {2})', p_refract(3), None)],
    'lit': [('s', [('s', 1), ('s', 1), ('s', 1)], ('v', 4), 'lit({0}, {1}, {2})', p_lit, None)],
    'sincos': [('s', [('s', 1)], ('v', 2), 'sincos2({0})', p_sincos, None)],
}

# Points for whole-vector built-ins (flattened inputs), keyed by (name, shape).
WPTS = {
    ('dot', 'v2'): ([[1, 2, 3, -4], [0.5, -1.5, 2, 2]], [[0, 0, 0, 0], [1e30, 1e30, 1e30, 1e30], [NAN, 1, 1, 1]]),
    ('dot', 'v3'): ([[1, 2, 3, -4, 0.5, 2], [0.25, -1, 2, 3, 3, -0.5]], [[INF, 0, 1, 0, 1, 1]]),
    ('dot', 'v4'): ([[1, 2, 3, 4, -1, 0.5, 2, -2]], []),
    ('lensq', 'v3'): ([[1, 2, -3], [0.5, 0.25, 2]], [[0, 0, 0]]),
    ('cross', 'v3'): ([[1, 2, 3, -4, 0.5, 2], [0, 0, 1, 1, 0, 0]], [[0, 0, 0, 0, 0, 0], [1, 2, 3, 2, 4, 6], [NAN, 0, 0, 1, 1, 1]]),
    ('mulvm', '2,3'): ([[1, 2, 1, 0, -1, 2, 3, 0.5]], []),
    ('mulvm', '3,3'): ([[1, -2, 0.5, 1, 2, 3, 0, 1, -1, 2, 0.5, 4]], []),
    ('mulmv', '2,3'): ([[1, 2, 3, 0, -1, 2, 2, 0.5, -1]], []),
    ('mulmv', '3,3'): ([[1, 2, 3, 0, -1, 2, 2, 0.5, -1, 1, 3, -2]], []),
    ('mulmm', '2,3,2'): ([[1, 2, 3, 0, -1, 2, 2, 0.5, -1, 1, 3, -2]], []),
    ('mulmm', '2,2,2'): ([[1, 2, 3, 4, 5, 6, 7, 8]], [[0, 0, 0, 0, 1, 1, 1, 1]]),
    ('transpose', '2,3'): ([[1, 2, 3, 4, 5, 6]], []),
    ('determinant', '2'): ([[3, 1, 2, 4], [1, 2, 2, 4]], []),
    ('determinant', '3'): ([[1, 2, 3, 0, 1, 4, 5, 6, 0], [2, 0, 1, 1, 3, 2, 1, 1, 1]], [[1, 2, 3, 2, 4, 6, 1, 1, 1]]),
    ('determinant', '4'): ([[2, 0, 1, 3, 1, 3, 2, 0, 1, 1, 1, 2, 0, 2, 1, 1], [1, 2, 3, 4, 0, 1, 2, 3, 1, 0, 1, 2, 2, 1, 0, 1]], []),
    ('reflect', 'v3'): ([[1, -1, 0.5, 0, 1, 0], [2, 1, -1, 0.5, 0.5, 0.5]], [[0, 0, 0, 0, 0, 0]]),
    ('dst', 'v4'): ([[1, 2, 3, 4, 5, 6, 7, 8]], []),
    ('length', 'v2'): ([[3, 4], [1, 1]], [[0, 0], [1e-30, 0], [1e-4, 0], [1e-4, 1e-4], [1e20, 1e20], [INF, 1], [NAN, 1]]),
    ('length', 'v3'): ([[1, 2, 2], [0.5, -1, 0.25]], [[0, 0, 0]]),
    ('distance', 'v3'): ([[1, 2, 2, 0, 0, 0], [0.5, -1, 0.25, 1, 1, 1]], [[1, 1, 1, 1, 1, 1], [1e-4, 0, 0, 0, 0, 0]]),
    ('normalize', 'v3'): ([[1, 2, 2], [0.5, -1, 0.25]], [[0, 0, 0], [1e-30, 0, 0], [1e-4, 0, 0]]),
    ('refract', 'v3'): ([[0.6, -0.8, 0, 0, 1, 0, 0.5], [0.25, -1, 0.5, 0, 1, 0, 1.25]], [[1, -0.1, 0, 0, 1, 0, 2], [0, -1, 0, 0, 1, 0, 1]]),
    ('lit', 's'): ([[0.5, 0.75, 2], [0.25, 0.5, 3]], [[0, 0.5, 2], [0.5, 0, 2], [-0.5, 0.5, 2], [0.5, 0.5, 0]]),
    ('sincos', 's'): ([[0.5], [-2]], [[NAN]]),
}

WHOLE_FIXED_CLOSED = {}

# ============================================================== cases


def tangent(i, k):
    """Deterministic small-integer tangents (exact in every type)."""
    return [1, -2, 3, 2, -1, 1, 2, -3, 1, 2][(i * 3 + k) % 10]


def adjoint(i, k):
    return [1, 2, -1, 3, 1, -2, 2, 1][(i + 2 * k) % 8]


def slang_type(kind, size, t):
    if kind == 's':
        return t
    if kind == 'v':
        return '%s%d' % (t, size)
    return '%s%dx%d' % (t, size[0], size[1])


def count(kind, size):
    if kind == 's':
        return 1
    if kind == 'v':
        return size
    return size[0] * size[1]


def ctor(kind, size, t, vals):
    if kind == 's':
        return vals[0]
    return '%s(%s)' % (slang_type(kind, size, t), ', '.join(vals))


def comps(kind, size, var):
    """Component expressions of a value (row-major for matrices)."""
    if kind == 's':
        return [var]
    if kind == 'v':
        return ['%s[%d]' % (var, i) for i in range(size)]
    return ['%s[%d][%d]' % (var, r, c) for r in range(size[0]) for c in range(size[1])]


def ew_case_list(name, t):
    """(shape, args as list of per-argument flat value lists, scalar point indices, special?)"""
    ar = EW[name][0]
    o, s = PTS[name]
    pts = [(p if isinstance(p, tuple) else (p,), False) for p in o] + [(p if isinstance(p, tuple) else (p,), True) for p in s]
    out = []
    for i, (p, sp) in enumerate(pts):
        out.append(('s', [[p[a]] for a in range(ar)], [i], sp))
    for sh in ew_shapes(name)[1:]:
        n = 3 if sh == 'v3' else 4
        idx = list(range(len(pts)))
        for j in range(0, len(idx), n):
            grp = idx[j:j + n]
            while len(grp) < n:
                grp = grp + idx[:n - len(grp)]
            out.append((sh, [[pts[g][0][a] for g in grp] for a in range(ar)], grp, any(pts[g][1] for g in grp)))
    return out, pts


class Prog:
    def __init__(self, name, t):
        self.name = name
        self.t = t
        self.fns = []
        self.cases = []
        self.slot = 0
        self.inputs = []

    def new_slots(self, n):
        s = list(range(self.slot, self.slot + n))
        self.slot += n
        return s


H = {'float': 2.0 ** -8, 'double': 2.0 ** -8, 'half': 2.0 ** -4}


def build_ew(prog, name):
    t = prog.t
    ar, expr, pf, pd, exact = EW[name]
    cases, pts = ew_case_list(name, t)
    for ci, (sh, args, grp, special) in enumerate(cases):
        if t == 'half' and name in ('cast_half',):
            continue
        kind, size = ('s', 1) if sh == 's' else (('v', 3) if sh == 'v3' else ('m', (2, 2)))
        n = count(kind, size)
        ty = slang_type(kind, size, t)
        args = [[q(v, t) for v in a] for a in args]
        tans = [[tangent(grp[k], a) for k in range(n)] for a in range(ar)]
        us = [adjoint(grp[k], 0) for k in range(n)]
        fn = 'w%d' % len(prog.fns)
        pn = ['a%d' % a for a in range(ar)]
        body = expr
        for bt in ('half', 'double', 'float'):
            body = body.replace(bt + '(', slang_type(kind, size, bt) + '(')
        body = body.replace('T(', ty + '(').format(*pn)
        if name == 'addassign':
            body = '{ %s r = a0; r += a1; return r; }' % ty
            prog.fns.append('[Differentiable] %s %s(%s) %s' % (ty, fn, ', '.join('%s %s' % (ty, p) for p in pn), body))
        else:
            prog.fns.append('[Differentiable] %s %s(%s) { return %s; }' % (ty, fn, ', '.join('%s %s' % (ty, p) for p in pn), body))
        c = {'kind': 'ew', 'name': name, 'shape': sh, 'n': n, 'ar': ar, 'args': args, 'tans': tans, 'u': us,
             'grp': grp, 'special': special, 'fn': fn, 'ty': ty, 'sk': kind, 'ss': size, 'h': H[t]}
        prog.cases.append(c)
        # second derivative and chained form for unary scalar built-ins at ordinary points
        if ar == 1 and sh == 's' and not special and name not in ('div_const0',):
            fn2 = 'w%d' % len(prog.fns)
            prog.fns.append('[Differentiable] %s %s(%s a0) { return %s(2.0f) * %s; }' % (
                t, fn2, t, t, expr.replace('T(', '%s(' % t).format('(a0 * %s(0.5f))' % t)))
            prog.cases.append({'kind': 'chain', 'name': name, 'shape': 's', 'n': 1, 'ar': 1,
                               'args': [[q(args[0][0] * 2, t)]], 'tans': [[1]], 'u': [1], 'grp': grp,
                               'special': False, 'fn': fn2, 'ty': t, 'sk': 's', 'ss': 1, 'h': H[t]})
            prog.cases.append({'kind': 'second', 'name': name, 'shape': 's', 'n': 1, 'ar': 1, 'args': args,
                               'tans': [[1]], 'u': [1], 'grp': grp, 'special': False, 'fn': fn, 'ty': t,
                               'sk': 's', 'ss': 1, 'h': H[t]})
        # direct calls of the built-in without a wrapper (scalar shape, the built-ins with rules)
        if sh == 's' and name in DIRECT:
            prog.cases.append({'kind': 'direct', 'name': name, 'shape': 's', 'n': 1, 'ar': ar, 'args': args,
                               'tans': tans, 'u': us, 'grp': grp, 'special': special, 'fn': DIRECT[name],
                               'ty': t, 'sk': 's', 'ss': 1, 'h': H[t]})


DIRECT = {n: n for n in ('abs', 'saturate', 'frac', 'sqrt', 'rcp', 'rsqrt', 'exp', 'log', 'sin', 'max', 'min', 'fmod',
                         'copysign', 'pow', 'atan2', 'clamp', 'lerp', 'mad', 'fma')}


def build_whole(prog, name):
    t = prog.t
    for (sh, argk, (rk, rs), expr, pf, oname) in WHOLE[name]:
        o, s = WPTS[(name, sh)]
        fn = 'w%d' % len(prog.fns)
        tys = [slang_type(k, sz, t) for (k, sz) in argk]
        rty = slang_type(rk, rs, t)
        pn = ['a%d' % i for i in range(len(argk))]
        if name == 'sincos':
            prog.fns.append('[Differentiable] %s %s(%s a0) { %s s; %s c; sincos(a0, s, c); return %s(s, c); }' % (
                rty, fn, t, t, t, rty))
        else:
            prog.fns.append('[Differentiable] %s %s(%s) { return %s; }' % (
                rty, fn, ', '.join('%s %s' % (ty, p) for ty, p in zip(tys, pn)), expr.format(*pn)))
        for pi, (pt, special) in enumerate([(p, False) for p in o] + [(p, True) for p in s]):
            flat = [q(float(v), t) for v in pt]
            args, k = [], 0
            for (ak, asz) in argk:
                c_ = count(ak, asz)
                args.append(flat[k:k + c_])
                k += c_
            tans = [[tangent(pi + a, i) for i in range(len(args[a]))] for a in range(len(args))]
            nout = count(rk, rs)
            us = [adjoint(pi, i) for i in range(nout)]
            prog.cases.append({'kind': 'whole', 'name': name, 'shape': sh, 'argk': argk, 'rk': rk, 'rs': rs,
                               'args': args, 'tans': tans, 'u': us, 'special': special, 'fn': fn, 'tys': tys,
                               'rty': rty, 'oracle': oname, 'h': H[t], 'pi': pi})


# ------------------------------------------------------------- program text


def arg_exprs(prog, c, form, vals_per_arg, kinds):
    """Expressions for argument values: literals or reads from the input buffer."""
    out = []
    t = prog.t
    for vals, (k, sz) in zip(vals_per_arg, kinds):
        es = []
        for v in vals:
            if form == 'comp':
                idx = len(prog.inputs)
                prog.inputs.append(f32bits(v))
                es.append('%s(asfloat(inBuf[%d]))' % (t, idx) if t != 'float' else 'asfloat(inBuf[%d])' % idx)
            else:
                es.append(lit(v, t))
        out.append(ctor(k, sz, t, es))
    return out


def emit_line(form, slot, expr):
    if form in ('comp', 'compc'):
        return 'outBuf[%d] = asuint(float(%s));' % (slot, expr)
    return 'emit(%d, float(%s));' % (slot, expr)


def case_kinds(c):
    if c['kind'] == 'whole':
        return c['argk'], (c['rk'], c['rs'])
    k = (c['sk'], c['ss'])
    return [k] * c['ar'], k


def case_lines(prog, c, form, slots):
    """Slang statements of one case; records output slot names in slots (list of (label, slot))."""
    t = prog.t
    kinds, (rk, rs) = case_kinds(c)
    L = []
    nm = lambda s: s  # noqa

    def out(label, expr):
        s = prog.new_slots(1)[0]
        slots.append((label, s))
        L.append(emit_line(form, s, expr))

    xs = arg_exprs(prog, c, form, c['args'], kinds)
    tys = [slang_type(k, sz, t) for (k, sz) in kinds]
    rty = slang_type(rk, rs, t)
    for i, (x, ty) in enumerate(zip(xs, tys)):
        L.append('%s x%d = %s;' % (ty, i, x))
    for i, (tv, (k, sz)) in enumerate(zip(c['tans'], kinds)):
        L.append('%s t%d = %s;' % (tys[i], i, ctor(k, sz, t, ['%s(%d.0f)' % (t, v) for v in tv])))
    L.append('%s uu = %s;' % (rty, ctor(rk, rs, t, ['%s(%d.0f)' % (t, v) for v in c['u']])))
    fn = c['fn']
    kind = c['kind']
    args = ', '.join('x%d' % i for i in range(len(kinds)))
    if kind == 'second':
        L.append('let r2 = fwd_diff(fwd_diff(%s))(diffPair(diffPair(x0, t0), diffPair(t0, %s(0.0f))));' % (fn, t))
        for j, e in enumerate(comps(rk, rs, 'r2.p.p')):
            out('p%d' % j, e)
        for j, e in enumerate(comps(rk, rs, 'r2.d.p')):
            out('d1_%d' % j, e)
        for j, e in enumerate(comps(rk, rs, 'r2.d.d')):
            out('d2_%d' % j, e)
        return L
    if kind != 'direct':
        L.append('%s pr = %s(%s);' % (rty, fn, args))
        for j, e in enumerate(comps(rk, rs, 'pr')):
            out('p%d' % j, e)
    L.append('let rf = fwd_diff(%s)(%s);' % (fn, ', '.join('diffPair(x%d, t%d)' % (i, i) for i in range(len(kinds)))))
    for j, e in enumerate(comps(rk, rs, 'rf.p')):
        out('fp%d' % j, e)
    for j, e in enumerate(comps(rk, rs, 'rf.d')):
        out('fd%d' % j, e)
    for i in range(len(kinds)):
        L.append('var q%d = diffPair(x%d);' % (i, i))
    L.append('bwd_diff(%s)(%s, uu);' % (fn, ', '.join('q%d' % i for i in range(len(kinds)))))
    for i, (k, sz) in enumerate(kinds):
        for j, e in enumerate(comps(k, sz, 'q%d.d' % i)):
            out('b%d_%d' % (i, j), e)
        for j, e in enumerate(comps(k, sz, 'q%d.p' % i)):
            out('bp%d_%d' % (i, j), e)
    if kind in ('ew', 'whole', 'chain'):
        # The step is a splat of the argument's own type: slangi computes vector-scalar
        # arithmetic wrongly (F24).
        hs = ['%s' % ctor(k, sz, t, ['%s(%.17gf)' % (t, c['h'])] * count(k, sz)) for (k, sz) in kinds]
        for sgn_, lab in ((1, 'fdp'), (-1, 'fdm')):
            pa = ', '.join('x%d %s %s * t%d' % (i, '+' if sgn_ > 0 else '-', hs[i], i) for i in range(len(kinds)))
            L.append('%s %s_v = %s(%s);' % (rty, lab, fn, pa))
            for j, e in enumerate(comps(rk, rs, '%s_v' % lab)):
                out('%s%d' % (lab, j), e)
    return L


def program_text(prog, form, record):
    prog.slot = 0
    if form == 'comp':
        prog.inputs = []
    lines = []
    body_cases = []
    for ci, c in enumerate(prog.cases):
        if form == 'main' and (c['special'] or any(v != v or v in (INF, -INF) for a in c['args'] for v in a)):
            continue
        slots = []
        cl = case_lines(prog, c, form, slots)
        body_cases.append((ci, cl))
        if record is not None:
            record.setdefault(ci, {})[form] = slots
    t = prog.t
    hdr = []
    nout = prog.slot
    if form in ('comp', 'compc'):
        for tg in ST_TARGETS:
            hdr.append('//TEST:COMPARE_COMPUTE(targets=%s, filecheck-buffer=CHECK):-output-using-type' % tg)
        if form == 'comp':
            hdr.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):name=inBuf' % ' '.join(str(v) for v in (prog.inputs or [0])))
            hdr.append('RWStructuredBuffer<uint> inBuf;')
        hdr.append('//TEST_INPUT:ubuffer(data=[%s], stride=4):out,name=outBuf' % ' '.join(['0'] * max(nout, 1)))
        hdr.append('RWStructuredBuffer<uint> outBuf;')
    else:
        hdr.append('[noinline] void emit(int slot, float v) { printf("%d %.9g\\n", slot, v); }')
    if t == 'half':
        hdr.append('// half')
    for f in prog.fns:
        lines.append(f)
    for ci, cl in body_cases:
        lines.append('void case%d()' % ci)
        lines.append('{')
        lines.extend('    ' + l for l in cl)
        lines.append('}')
    if form in ('comp', 'compc'):
        lines.append('[numthreads(1,1,1)]')
        lines.append('void computeMain()')
    elif form == 'exe':
        lines.append('export __extern_cpp int main()')
    else:
        lines.append('void main()')
    lines.append('{')
    for ci, _ in body_cases:
        lines.append('    case%d();' % ci)
    if form == 'exe':
        lines.append('    return 0;')
    lines.append('}')
    if form in ('comp', 'compc'):
        lines.append('// CHECK: this-line-never-matches')
    return '\n'.join(hdr + lines) + '\n'


# ============================================================== oracle


def oracle_queries(prog):
    """Exact rule values for the cases of exact built-ins (all inputs finite)."""
    qs = {}
    for ci, c in enumerate(prog.cases):
        if c['kind'] not in ('ew', 'whole', 'direct'):
            continue
        if any(v != v or v in (INF, -INF) for a in c['args'] for v in a):
            continue
        if c['name'] in ('fmod', 'div') and any(v == 0 for v in c['args'][1]):
            continue
        if c['name'] == 'smoothstep' and any(a == b for a, b in zip(c['args'][0], c['args'][1])):
            continue
        if c['kind'] == 'whole':
            if not c['oracle']:
                continue
            fn, shape = c['oracle'].split()
        else:
            if c['name'] not in ORACLE_EW:
                continue
            fn = ORACLE_NAME.get(c['name'], c['name'])
            if fn is None:
                continue
            shape = {'s': 's', 'v3': 'v3', 'm2x2': 'm2x2'}[c['shape']]
            if c['name'] == 'smoothstep':
                pass
        if fn == 'lensq':
            xs = c['args'][0]
            ds = c['tans'][0]
        else:
            xs = [v for a in c['args'] for v in a]
            ds = [v for a in c['tans'] for v in a]
        line = '%d %s %s | %s | %s | %s' % (ci, fn, shape, ' '.join(rstr(Fr(v)) for v in xs),
                                           ' '.join(str(v) for v in ds), ' '.join(str(v) for v in c['u']))
        qs[ci] = line
    if not qs:
        return {}
    pr = subprocess.run([ORACLE], input='\n'.join(qs.values()) + '\n', capture_output=True, text=True, timeout=120)
    res = {}
    for l in pr.stdout.splitlines():
        parts = l.split()
        if len(parts) < 2 or parts[1] == 'ERR':
            continue
        ci = int(parts[0])
        d, cur = {}, None
        for p in parts[1:]:
            if p in ('P', 'F', 'B', 'M'):
                cur = p
                d[cur] = []
            else:
                d[cur].append(p)
        res[ci] = d
    return res


# ============================================================== gen

ALL_EW = list(EW.keys())
ALL_WHOLE = list(WHOLE.keys())


def cmd_gen(a):
    os.makedirs(a.dir, exist_ok=True)
    types = a.types.split(',')
    names = a.only.split(',') if a.only else ALL_EW + ALL_WHOLE
    for t in types:
        for name in names:
            prog = Prog(name, t)
            if name in EW:
                build_ew(prog, name)
            else:
                build_whole(prog, name)
            if not prog.cases:
                continue
            groups = [('%s_%s' % (name, t), prog.cases)]
            if t == 'half':
                # Host C++ has no arithmetic on half vectors (not an autodiff matter), so the
                # scalar half cases go in their own program.
                groups = [('%s_half' % name, [c for c in prog.cases if c.get('sk', 's') == 's' and
                                                all(k == 's' for k, _ in c.get('argk', [('s', 1)]))]),
                          ('%s_halfv' % name, [c for c in prog.cases if not (c.get('sk', 's') == 's' and
                                               all(k == 's' for k, _ in c.get('argk', [('s', 1)])))])]
            for pn, cs in groups:
                if not cs:
                    continue
                prog.cases = cs
                write_prog(a.dir, pn, name, t, prog)
    print('generated', len(glob.glob(os.path.join(a.dir, '*.json'))), 'programs in', a.dir)


def write_prog(d, pn, name, t, prog):
    """Write the four program forms and the case file of one program."""
    record = {}
    for form in ('exe', 'main', 'comp', 'compc'):
        txt = program_text(prog, form, record)
        open(os.path.join(d, '%s.%s.slang' % (pn, form)), 'w').write(txt)
    orc = oracle_queries(prog)
    meta = {'name': name, 'type': t, 'cases': prog.cases, 'slots': record, 'oracle': orc}
    json.dump(meta, open(os.path.join(d, pn + '.json'), 'w'))


# ============================================================== run


def sh(cmd, timeout=60, env=None, cwd=None):
    e = dict(os.environ)
    e['DYLD_LIBRARY_PATH'] = LIB
    if env:
        e.update(env)
    try:
        pr = subprocess.run([TIMEOUT, str(timeout)] + cmd, capture_output=True, env=e, cwd=cwd)
        rc = pr.returncode
        if rc == 124:
            return 'timeout', '', ''
        return rc, pr.stdout.decode('utf-8', 'replace'), pr.stderr.decode('utf-8', 'replace')
    except Exception as ex:  # noqa
        return 'exc', '', str(ex)


def first_error(text):
    for pat in (r'[^\n]*\berror :[^\n]*', r'VM [^\n]*', r'Assertion[^\n]*', r'assert[^\n]*', r'error\[?E?\d*\]?[^\n]*', r'Segmentation[^\n]*',
                r'internal error[^\n]*', r'[^\n]*VUID[^\n]*', r'[^\n]*invalid[^\n]*'):
        m = re.search(pat, text, re.I)
        if m:
            return m.group(0)[:300]
    return text.strip()[-300:]


def with_release_asserts(cmd, res, **kw):
    msg = (res.get('msg') or '')
    if 'assert' in msg.lower() or 'E99999' in msg or 'E99997' in msg:
        rc, out, err = sh(cmd, env={'SLANG_ASSERT': 'release-assert-only'}, **kw)
        res['release_assert_only'] = {'rc': rc, 'msg': first_error(out + err) if rc != 0 else 'ok'}
    return res


def parse_printed(text):
    vals = {}
    for m in re.finditer(r'^(\d+) (\S+)$', text, re.M):
        s = m.group(2).lower()
        try:
            v = float(s.replace('-nan', 'nan'))
        except ValueError:
            continue
        vals[int(m.group(1))] = f32bits(v) if v == v else 0x7fc00000
    return vals


def r_host(d, n, form):
    f = os.path.join(d, '%s.%s.slang' % (n, form))
    if form == 'main':
        cmd = [BIN + '/slangi', f]
        rc, out, err = sh(cmd, timeout=60)
        vals = parse_printed(out)
        if rc != 0:
            r = {'status': 'error', 'msg': first_error(out + err), 'vals': vals}
            return with_release_asserts(cmd, r, timeout=60)
        return {'status': 'ok', 'vals': vals}
    exe = os.path.join(d, n + '.exe')
    cmd = [BIN + '/slangc', f, '-target', 'exe', '-o', exe, '-Xgenericcpp', '-I' + os.path.join(REPO, 'include')]
    rc, out, err = sh(cmd, timeout=120)
    if rc == 'timeout':
        return {'status': 'timeout', 'msg': 'slangc -target exe over 120 s'}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)}, timeout=120)
    rc, out, err = sh([exe], timeout=60)
    if os.path.exists(exe):
        os.remove(exe)
    vals = parse_printed(out)
    if rc != 0:
        return {'status': 'error', 'msg': 'exit %s %s' % (rc, err[-200:]), 'vals': vals}
    return {'status': 'ok', 'vals': vals}


def r_metal(d, n):
    f = os.path.join(d, '%s.comp.slang' % n)
    mf = os.path.join(d, '%s.metal' % n)
    cmd = [BIN + '/slangc', f, '-target', 'metal', '-entry', 'computeMain', '-stage', 'compute', '-o', mf]
    rc, out, err = sh(cmd, timeout=60)
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)}, timeout=60)
    msl = open(mf).read()
    src = open(f).read()
    bufs = {}
    for m in re.finditer(r'(\w+)\s*\[\[buffer\((\d+)\)\]\]', msl):
        bufs[m.group(1)] = int(m.group(2))
    spec = []
    for m in re.finditer(r'//TEST_INPUT:ubuffer\(data=\[([^\]]*)\][^)]*\):(?:out,)?name=(\w+)', src):
        words = m.group(1).split()
        idx = [v for k, v in bufs.items() if k.startswith(m.group(2))]
        if not idx:
            continue
        spec.append('buf %d %d %s' % (idx[0], len(words), ' '.join(words)))
    sp = mf + '.spec'
    open(sp, 'w').write('\n'.join(spec) + '\n')
    rc, out, err = sh([MTLRUN, mf, 'computeMain', 'safe', sp], timeout=60)
    os.remove(sp)
    if rc != 0:
        return {'status': 'error', 'msg': first_error(out + err)}
    obuf = [v for k, v in bufs.items() if k.startswith('outBuf')]
    if not obuf:
        return {'status': 'error', 'msg': 'no output buffer in MSL'}
    m = re.search(r'^buffer\(%d\):([^\n]*)' % obuf[0], out, re.M)
    if not m:
        return {'status': 'error', 'msg': 'no output buffer'}
    return {'status': 'ok', 'vals': {i: int(x) % (1 << 32) for i, x in enumerate(m.group(1).split())}}


def r_compile(d, n, target):
    f = os.path.join(d, n + '.comp.slang')
    ext = {'hlsl': 'hlsl', 'wgsl': 'wgsl', 'glsl': 'glsl', 'spirv': 'spv', 'metal': 'metal2'}[target]
    o = os.path.join(d, '%s.%s' % (n, ext))
    tg = 'metal' if target == 'metal' else target
    cmd = [BIN + '/slangc', f, '-target', tg, '-entry', 'computeMain', '-stage', 'compute', '-o', o]
    if target == 'hlsl':
        # Shader model 6: Slang then writes `select` for a vector condition, which dxc's
        # HLSL 2021 (the version Slang itself asks dxc for) requires.
        cmd += ['-profile', 'sm_6_2']
    rc, out, err = sh(cmd, env={'SLANG_RUN_SPIRV_VALIDATION': '1'}, timeout=120)
    if rc == 'timeout':
        return {'status': 'timeout', 'msg': 'slangc over 120 s'}
    if rc != 0:
        return with_release_asserts(cmd, {'status': 'error', 'msg': first_error(out + err)}, timeout=120)
    res = {'status': 'compiled'}
    if target == 'hlsl':
        prof = 'cs_6_2'
        rc, out, err = sh(['/usr/local/bin/dxc', '-T', prof, '-E', 'computeMain', '-HV', '2021',
                           '-enable-16bit-types', o, '-Fo', o + '.dxil'], timeout=60)
        res['dxc'] = 'ok' if rc == 0 else first_error(out + err)
        if os.path.exists(o + '.dxil'):
            os.remove(o + '.dxil')
    if target == 'glsl':
        rc, out, err = sh(['glslangValidator', '-S', 'comp', '--target-env', 'vulkan1.2', o, '-o', o + '.spv'], timeout=60)
        res['glslang'] = 'ok' if rc == 0 else first_error(out + err)
        if os.path.exists(o + '.spv'):
            os.remove(o + '.spv')
    if os.path.exists(o):
        os.remove(o)
    return res


def actual_result(path):
    txt = open(path, errors='replace').read()
    if not txt.startswith('type:'):
        return {'status': 'error', 'msg': first_error(txt)}
    vals = [int(x) & 0xffffffff for x in re.findall(r'^\s*(-?\d+)\s*$', txt, re.M)]
    return {'status': 'ok', 'vals': dict(enumerate(vals))}


def run_slang_test(d, names, jobs, targets=ST_TARGETS):
    """Copy comp/compc forms into tests/lean-verify-diffrules/, with a passing test after each
    program (slang-test stops after 32 consecutive failures; every real test here fails its
    deliberate CHECK line so that the actual output is written), run slang-test once."""
    td = TESTDIR
    if os.path.exists(td):
        shutil.rmtree(td)
    os.makedirs(td)
    for n in names:
        for form in ('comp', 'compc'):
            src = open(os.path.join(d, '%s.%s.slang' % (n, form))).read().split('\n')
            src = [ln for ln in src if not (ln.startswith('//TEST:COMPARE_COMPUTE(targets=')
                                            and ln[len('//TEST:COMPARE_COMPUTE(targets='):].split(',')[0] not in targets)]
            open(os.path.join(td, '%s_%s.slang' % (n, form)), 'w').write('\n'.join(src))
        if tuple(targets) == ('vk',):
            # A passing test on the same target, so that the scheduler, which runs GPU tests
            # together, never sees 32 failures in a row.
            zp = ('//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type\n'
                  '//TEST_INPUT:ubuffer(data=[0], stride=4):out,name=outBuf\n'
                  'RWStructuredBuffer<uint> outBuf;\n'
                  '[numthreads(1, 1, 1)] void computeMain() { outBuf[0] = 7; }\n// CHECK: 7\n')
        else:
            zp = '//TEST:INTERPRET(filecheck=CHECK):\nvoid main() { printf("ok\\n"); }\n// CHECK: ok\n'
        for k in range(2):
            open(os.path.join(td, '%s_zpass%d.slang' % (n, k)), 'w').write(zp)
    rel = os.path.relpath(td, REPO)
    t0 = time.time()
    rc, out, err = sh([BIN + '/slang-test', '-server-count', str(jobs), rel + '/'], timeout=2400, cwd=REPO)
    log = out + err
    open(os.path.join(d, 'slang-test.log'), 'w').write(log)
    results = {}
    for n in names:
        for form, pre in (('comp', 'st'), ('compc', 'stc')):
            base = '%s/%s_%s.slang' % (rel, n, form)
            for i, tg in enumerate(targets):
                tname = base if i == 0 else '%s.%d' % (base, i)
                key = '%s-%s' % (pre, tg)
                full = "'%s (%s)'" % (tname, tg)
                act = os.path.join(td, '%s_%s.slang%s.%s.actual.txt' % (n, form, '' if i == 0 else '.%d' % i, tg))
                if os.path.exists(act):
                    results.setdefault(n, {})[key] = actual_result(act)
                elif re.search(r'ignored test: ' + re.escape(full), log):
                    results.setdefault(n, {})[key] = {'status': 'skip', 'msg': 'ignored'}
                elif rc == 'timeout':
                    results.setdefault(n, {})[key] = {'status': 'timeout'}
                else:
                    m = re.search(re.escape(full) + r'[^\n]*\n((?:[^\n]*\n){0,6})', log)
                    results.setdefault(n, {})[key] = {'status': 'error', 'msg': first_error(m.group(1)) if m else 'no result'}
    shutil.rmtree(td)
    return results, time.time() - t0


LOCAL = {
    'exe': lambda d, n: r_host(d, n, 'exe'),
    'slangi': lambda d, n: r_host(d, n, 'main'),
    'metal': r_metal,
    'hlsl': lambda d, n: r_compile(d, n, 'hlsl'),
    'glsl': lambda d, n: r_compile(d, n, 'glsl'),
    'wgsl': lambda d, n: r_compile(d, n, 'wgsl'),
    'metalc': lambda d, n: r_compile(d, n, 'metal'),
    'spirv': lambda d, n: r_compile(d, n, 'spirv'),
}


def cmd_run(a):
    d = a.dir
    names = sorted(os.path.basename(p)[:-5] for p in glob.glob(os.path.join(d, '*.json'))
                   if os.path.exists(p[:-5] + '.comp.slang'))
    if a.only:
        names = [n for n in names if n.split('_')[0] in a.only.split(',') or n in a.only.split(',')]
    runners = a.runners.split(',')
    rp = os.path.join(d, 'results.json')
    results = json.load(open(rp)) if os.path.exists(rp) else {}
    if not os.path.exists(MTLRUN) and 'metal' in runners:
        raise SystemExit('Metal runner not found: build formal/tools/mtlrun.m into ' + MTLRUN)
    jobs = []
    for n in names:
        meta = json.load(open(os.path.join(d, n + '.json')))
        for r in runners:
            if r == 'st':
                continue
            if r in ('metal',) and meta['type'] == 'double':
                results.setdefault(n, {})[r] = {'status': 'skip', 'msg': 'no double on Metal'}
                continue
            jobs.append((n, r))
    t0 = time.time()
    with ThreadPoolExecutor(max_workers=a.jobs) as ex:
        futs = {ex.submit(LOCAL[r], d, n): (n, r) for n, r in jobs}
        for f in futs:
            n, r = futs[f]
            try:
                results.setdefault(n, {})[r] = f.result()
            except Exception as e:  # noqa
                results.setdefault(n, {})[r] = {'status': 'exc', 'msg': str(e)}
    print('local runners: %d jobs in %.0f s' % (len(jobs), time.time() - t0))
    json.dump(results, open(rp, 'w'))
    if 'st' in runners:
        st, dt = run_slang_test(d, names, a.jobs, tuple(a.st_targets.split(',')))
        for n, v in st.items():
            results.setdefault(n, {}).update(v)
        print('slang-test: %d programs in %.0f s' % (len(names), dt))
    json.dump(results, open(rp, 'w'))


# ============================================================== report


def isfin(v):
    return v == v and v not in (INF, -INF)


def tol_for(t, cls):
    # Every runner prints float(v): a double result is compared at float precision.
    base = {'float': 2e-5, 'double': 2e-5, 'half': 4e-3}[t]
    return {'closed': base * 8, 'fd': {'float': 2e-2, 'double': 2e-2, 'half': 0.25}[t]}[cls]


def qo(v, t):
    """A reference value as the runner prints it: rounded to t, then to float."""
    return q(q(v, t), 'float')


def close(a, b, rt, at=None):
    if a != a and b != b:
        return True
    if not (isfin(a) and isfin(b)):
        return a == b
    at = rt if at is None else at
    return abs(a - b) <= rt * max(abs(a), abs(b)) + at


def val_of(vals, slot):
    if slot not in vals:
        return None
    return bits2f(vals[slot])


def case_reference(c, t):
    """Python primal, Jacobian-vector product and vector-Jacobian product at the case's point,
    from the closed form (None where the derivative does not exist)."""
    kind = c['kind']
    if kind in ('ew', 'direct', 'chain', 'second'):
        ar, expr, pf, pd, exact = EW[c['name']]
        n = c['n']
        P, F, B = [], [], [[None] * n for _ in range(ar)]
        ok = True
        for k in range(n):
            x = [c['args'][a][k] for a in range(ar)]
            if kind == 'chain':
                x = [x[0] / 2]
            try:
                pv = pf(*x)
            except (ValueError, ZeroDivisionError, OverflowError):
                pv = NAN
            try:
                g = pd(*x) if all(isfin(v) for v in x) else None
            except (ValueError, ZeroDivisionError, OverflowError):
                g = None
            if kind == 'chain':
                pv = 2 * pv
            P.append(pv)
            if g is None:
                F.append(None)
                for a in range(ar):
                    B[a][k] = None
                continue
            F.append(sum(g[a] * c['tans'][a][k] for a in range(ar)))
            for a in range(ar):
                B[a][k] = g[a] * c['u'][k]
        if kind == 'second':
            x = c['args'][0][0]
            h = 1e-5 * max(1.0, abs(x))
            try:
                g1 = pd(x + h)
                g0 = pd(x - h)
                d2 = (g1[0] - g0[0]) / (2 * h) if g1 and g0 else None
            except (ValueError, ZeroDivisionError, OverflowError):
                d2 = None
            return {'P': P, 'F': F, 'B': B, 'D2': d2}
        return {'P': P, 'F': F, 'B': B}
    # whole-vector: closed form by high-precision central difference of the Python primal is
    # NOT used; the closed-form Jacobian is built per built-in.
    flat = [v for a in c['args'] for v in a]
    pf = [w for w in WHOLE[c['name']] if w[0] == c['shape']][0][4]
    try:
        P = pf(flat)
    except (ValueError, ZeroDivisionError, OverflowError):
        P = None
    J = whole_jacobian(c['name'], c['shape'], flat, pf)
    if J is None or P is None:
        return {'P': P, 'F': None, 'B': None}
    tan = [v for a in c['tans'] for v in a]
    F = [sum(J[o][i] * tan[i] for i in range(len(flat))) for o in range(len(J))]
    Bf = [sum(J[o][i] * c['u'][o] for o in range(len(J))) for i in range(len(flat))]
    return {'P': P, 'F': F, 'B': Bf}


def whole_jacobian(name, shape, x, pf):
    """Closed-form Jacobians (rows: outputs, columns: flattened inputs)."""
    if not all(isfin(v) for v in x):
        return None
    n_in = len(x)
    if name in ('dot', 'lensq', 'cross', 'mulvm', 'mulmv', 'mulmm', 'transpose', 'determinant', 'reflect', 'dst'):
        # polynomial: exact derivative by symbolic perturbation with rationals
        P0 = [Fr(v) for v in pf([Fr(v) for v in x])]
        J = []
        cols = []
        eps = Fr(1, 1 << 40)
        for i in range(n_in):
            xp = [Fr(v) for v in x]
            xm = [Fr(v) for v in x]
            xp[i] += eps
            xm[i] -= eps
            fp = pf(xp)
            fm = pf(xm)
            cols.append([float((Fr(a) - Fr(b)) / (2 * eps)) for a, b in zip(fp, fm)])
        return [[cols[i][o] for i in range(n_in)] for o in range(len(P0))]
    if name == 'length':
        L = vlen(x)
        return None if L == 0 else [[v / L for v in x]]
    if name == 'distance':
        n = len(x) // 2
        dvec = [x[n + i] - x[i] for i in range(n)]
        L = vlen(dvec)
        if L == 0:
            return None
        return [[-dv / L for dv in dvec] + [dv / L for dv in dvec]]
    if name == 'normalize':
        L = vlen(x)
        if L == 0:
            return None
        nv = [v / L for v in x]
        return [[((1.0 if i == j else 0.0) - nv[i] * nv[j]) / L for j in range(len(x))] for i in range(len(x))]
    if name == 'sincos':
        return [[math.cos(x[0])], [-math.sin(x[0])]]
    if name == 'lit':
        nl, nh, m = x
        if nl == 0 or nh <= 0:
            return None
        if nl < 0:
            return [[0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0]]
        return [[0, 0, 0], [1, 0, 0], [0, m * nh ** (m - 1), nh ** m * math.log(nh)], [0, 0, 0]]
    if name == 'refract':
        n = 3
        i, nn, eta = x[:n], x[n:2 * n], x[2 * n]
        d = sum(a * b for a, b in zip(i, nn))
        k = 1 - eta * eta * (1 - d * d)
        if k <= 0:
            return None if k == 0 else [[0.0] * n_in for _ in range(n)]
        sk = math.sqrt(k)
        # r_j = eta i_j - (eta d + sqrt k) n_j
        dk_dd = 2 * eta * eta * d
        dk_deta = -2 * eta * (1 - d * d)
        J = []
        for j in range(n):
            row = [0.0] * n_in
            for t in range(n):
                dd_dit, dd_dnt = nn[t], i[t]
                c_ = -(eta + dk_dd / (2 * sk)) * nn[j]
                row[t] = (eta if t == j else 0.0) + c_ * dd_dit
                row[n + t] = c_ * dd_dnt - ((eta * d + sk) if t == j else 0.0)
            row[2 * n] = i[j] - (d + dk_deta / (2 * sk)) * nn[j]
            J.append(row)
        return J
    return None


def report_prog(n, meta, res, findings, totals):
    t = meta['type']
    orc = meta['oracle']
    per_case_vals = {}
    for ci, c in enumerate(meta['cases']):
        ci_s = str(ci)
        slots_by_form = meta['slots'].get(ci_s, {})
        ref = case_reference(c, t)
        o = orc.get(ci_s)
        for runner, rr in sorted(res.items()):
            form = {'exe': 'exe', 'slangi': 'main', 'metal': 'comp'}.get(runner)
            if runner.startswith('st-'):
                form = 'comp'
            elif runner.startswith('stc-'):
                form = 'compc'
            if form is None:
                continue
            if form not in slots_by_form:
                continue
            key = (n, ci, runner)
            if rr.get('status') not in ('ok', 'error') or 'vals' not in rr:
                totals.setdefault(runner, {}).setdefault('no-run', 0)
                totals[runner]['no-run'] += 1
                continue
            vals = {int(k): v for k, v in rr['vals'].items()}
            sl = dict(slots_by_form[form])
            got = {lab: val_of(vals, s) for lab, s in sl.items()}
            if any(v is None for v in got.values()):
                totals.setdefault(runner, {}).setdefault('missing', 0)
                totals[runner]['missing'] += 1
                continue
            per_case_vals[(ci, runner)] = got
            check_case(n, ci, c, t, runner, got, ref, o, findings, totals)
    # cross-runner comparison of identical slots (exe as reference when present)
    for ci, c in enumerate(meta['cases']):
        rv = {r: v for (cj, r), v in per_case_vals.items() if cj == ci}
        if len(rv) < 2:
            continue
        base_r = 'exe' if 'exe' in rv else sorted(rv)[0]
        for r, v in rv.items():
            if r == base_r:
                continue
            diff = [lab for lab in v if lab in rv[base_r] and not close(v[lab], rv[base_r][lab], tol_for(t, 'closed'))]
            if diff:
                findings.append({'prog': n, 'case': ci, 'runner': r, 'class': 'runners', 'name': c['name'],
                                 'shape': c['shape'], 'kind': c['kind'], 'special': c['special'],
                                 'labels': diff[:6], 'vs': base_r,
                                 'got': [v[l] for l in diff[:6]], 'ref': [rv[base_r][l] for l in diff[:6]]})


def fval(s):
    return float(Fr(s))


def check_case(n, ci, c, t, runner, got, ref, o, findings, totals):
    tot = totals.setdefault(runner, {})

    def add(cls, ok, info=None):
        tot.setdefault(cls, [0, 0])
        tot[cls][0 if ok else 1] += 1
        if not ok:
            f = {'prog': n, 'case': ci, 'runner': runner, 'class': cls, 'name': c['name'], 'shape': c['shape'],
                 'kind': c['kind'], 'special': c['special'], 'args': c['args'], 'tans': c['tans'], 'u': c['u']}
            f.update(info or {})
            findings.append(f)

    kind = c['kind']
    if kind == 'second':
        d2 = got.get('d2_0')
        if ref.get('D2') is not None:
            add('second', close(d2, ref['D2'], 1e-2 if t != 'half' else 0.2, 1e-3),
                {'got': d2, 'ref': ref['D2']})
        d1 = got.get('d1_0')
        if ref['F'][0] is not None:
            add('second-d1', close(d1, ref['F'][0], tol_for(t, 'closed')), {'got': d1, 'ref': ref['F'][0]})
        return
    nout = len([l for l in got if l.startswith('fd') and l[2:].isdigit()])
    fwd = [got['fd%d' % j] for j in range(nout)]
    fprim = [got['fp%d' % j] for j in range(nout)]
    kinds, _ = case_kinds(c)
    bwd = []
    bpr = []
    for i, (k, sz) in enumerate(kinds):
        cnt = count(k, sz)
        bwd.append([got['b%d_%d' % (i, j)] for j in range(cnt)])
        bpr.append([got['bp%d_%d' % (i, j)] for j in range(cnt)])
    # fwd primal vs primal
    if 'p0' in got:
        prim = [got['p%d' % j] for j in range(nout)]
        add('fwd-primal', all(close(a, b, tol_for(t, 'closed')) for a, b in zip(fprim, prim)),
            {'got': fprim, 'ref': prim})
    else:
        prim = fprim
    # bwd leaves primals alone (guide 07-autodiff.md:977)
    add('bwd-primal', all((a == qo(b, t)) or (a != a and b != b) for a, b in zip([v for l in bpr for v in l], [v for l in c['args'] for v in l])),
        {'got': bpr, 'ref': c['args']})
    # adjoint identity
    tan = [v for a in c['tans'] for v in a]
    lhs = sum(u * f for u, f in zip(c['u'], fwd))
    rhs = sum(b * d for b, d in zip([v for l in bwd for v in l], tan))
    if isfin(lhs) and isfin(rhs):
        add('adj', close(lhs, rhs, tol_for(t, 'closed') * 4, 1e-6), {'got': rhs, 'ref': lhs})
    elif not (lhs != lhs and rhs != rhs) and not (lhs == rhs):
        add('adj-nonfinite', False, {'got': rhs, 'ref': lhs})
    # NaN in derivative outputs while primal output finite
    if all(isfin(p) for p in prim) and all(isfin(v) for a in c['args'] for v in a):
        nf = [v for v in fwd + [x for l in bwd for x in l] if not isfin(v)]
        add('nonfinite-deriv', not nf, {'got': nf})
    # oracle (exact rule values): only where every input is a small dyadic number, so that the
    # rational values are also the float values (no rounding, no overflow)
    small = all(isfin(v) and abs(v) <= 4096 and (Fr(v) * 4096).denominator == 1 for a in c['args'] for v in a)
    if o and small:
        P = [fval(s) for s in o['P']]
        F = [fval(s) for s in o['F']]
        B = [fval(s) for s in o['B']]
        M = [fval(s) for s in o.get('M', [])]
        add('exact-primal', all(qo(a, t) == b for a, b in zip(P, prim)) if kind != 'direct' else True,
            {'got': prim, 'ref': P})
        add('exact-fwd', all(qo(a, t) == b for a, b in zip(F, fwd)), {'got': fwd, 'ref': F})
        flat_b = [v for l in bwd for v in l]
        if c['name'] in ('lensq',):
            pass
        add('exact-bwd', all(qo(a, t) == b for a, b in zip(B, flat_b)), {'got': flat_b, 'ref': B})
        if not c['special']:
            add('rule-vs-math', all(a == b for a, b in zip(F, M)), {'got': F, 'ref': M})
    # closed form
    if ref.get('F') is not None and ref.get('P') is not None:
        tolc = tol_for(t, 'closed')
        if kind != 'direct' and all(isfin(v) for a in c['args'] for v in a):
            pr = [qo(v, t) if v is not None else None for v in ref['P']]
            okp = all(v is None or close(a, v, tolc, tolc) for a, v in zip(prim, pr))
            add('closed-primal', okp, {'got': prim, 'ref': ref['P']})
        Fr_ = ref['F']
        if all(v is not None for v in Fr_):
            add('closed-fwd', all(close(a, b, tolc, tolc) for a, b in zip(fwd, Fr_)), {'got': fwd, 'ref': Fr_})
        Bf = ref['B']
        if Bf is not None:
            flat_ref = [v for l in Bf for v in l] if isinstance(Bf[0], list) else Bf
            if all(v is not None for v in flat_ref):
                flat_b = [v for l in bwd for v in l]
                add('closed-bwd', all(close(a, b, tolc, tolc) for a, b in zip(flat_b, flat_ref)),
                    {'got': flat_b, 'ref': flat_ref})
        # finite difference (ordinary points only)
        if 'fdp0' in got and not c['special'] and all(v is not None for v in Fr_):
            h = c['h']
            fdv = [(got['fdp%d' % j] - got['fdm%d' % j]) / (2 * h) for j in range(nout)]
            add('fd', all(close(a, b, tol_for(t, 'fd'), tol_for(t, 'fd')) for a, b in zip(fwd, fdv)),
                {'got': fwd, 'ref': fdv})


def cmd_report(a):
    d = a.dir
    results = json.load(open(os.path.join(d, 'results.json')))
    findings, totals = [], {}
    compile_status = {}
    for n in sorted(results):
        meta = json.load(open(os.path.join(d, n + '.json')))
        res = results[n]
        for r, v in res.items():
            if v.get('status') not in ('ok',):
                compile_status.setdefault(r, []).append((n, v.get('status'), v.get('msg', ''), v.get('release_assert_only'),
                                                         v.get('dxc'), v.get('glslang')))
            elif r in ('hlsl', 'glsl'):
                pass
            if r in ('hlsl', 'glsl') and v.get('status') == 'compiled':
                sub = v.get('dxc') or v.get('glslang')
                if sub != 'ok':
                    compile_status.setdefault(r + '-validator', []).append((n, 'invalid', sub))
        report_prog(n, meta, res, findings, totals)
    out = {'totals': totals, 'findings': findings, 'compile': compile_status}
    if a.json:
        json.dump(out, open(a.json, 'w'), indent=1, default=str)
    print('== totals per runner (class: pass/fail)')
    for r in sorted(totals):
        print(' ', r, ' '.join('%s=%s' % (k, '%d/%d' % tuple(v) if isinstance(v, list) else v) for k, v in sorted(totals[r].items())))
    print('== runs that did not complete (runner: program status message)')
    for r in sorted(compile_status):
        items = compile_status[r]
        print('  %s: %d' % (r, len(items)))
        if a.verbose:
            for it in items[:400]:
                print('     ', it)
    print('== failed comparisons by (class, built-in)')
    agg = {}
    for f in findings:
        k = (f['class'], f['name'], f['prog'].rsplit('_', 1)[1])
        agg.setdefault(k, []).append(f)
    for k in sorted(agg):
        fs = agg[k]
        runners = sorted(set(f['runner'] for f in fs))
        f0 = fs[0]
        print('  %-16s %-12s %-6s n=%-4d runners=%s  e.g. case %s %s %s args=%s got=%s ref=%s' % (
            k[0], k[1], k[2], len(fs), ','.join(runners), f0['case'], f0.get('shape'), f0.get('kind'),
            str(f0.get('args'))[:80], str(f0.get('got'))[:120], str(f0.get('ref'))[:120]))


def main():
    ap = argparse.ArgumentParser()
    sp = ap.add_subparsers(dest='cmd')
    g = sp.add_parser('gen')
    g.add_argument('dir')
    g.add_argument('--types', default='float,double,half')
    g.add_argument('--only', default='')
    r = sp.add_parser('run')
    r.add_argument('dir')
    r.add_argument('--jobs', type=int, default=3)
    r.add_argument('--runners', default='exe,slangi,metal,hlsl,glsl,wgsl,metalc,spirv,st')
    r.add_argument('--only', default='')
    r.add_argument('--st-targets', default=','.join(ST_TARGETS))
    rp = sp.add_parser('report')
    rp.add_argument('dir')
    rp.add_argument('--json', default='')
    rp.add_argument('--verbose', action='store_true')
    a = ap.parse_args()
    {'gen': cmd_gen, 'run': cmd_run, 'report': cmd_report}[a.cmd](a)


if __name__ == '__main__':
    main()

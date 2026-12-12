/-
What the implementation does (Slang at 986e2f3d82), for builtin scalars.

Every definition cites the C++ it transcribes. Paths are relative to the repository root.
-/
import Slang.Conv.Scalar

namespace Slang.Conv.Impl
open Slang.Conv Scalar

/-! ## Conversion cost constants (source/slang/ast/slang-ast-support-types.h:91-192) -/

def cNone : Nat := 0                          -- :93
def cInRangeIntLit : Nat := 23                -- :108
def cInRangeIntLitSignedToUnsigned : Nat := 32 -- :109
def cInRangeIntLitUnsignedToSigned : Nat := 81 -- :110
def cBoolToInt : Nat := 120                   -- :121
def cRankPromotion : Nat := 150               -- :123
def cUnsignedToSignedPromotion : Nat := 200   -- :131
def cSameSizeUnsignedToSigned : Nat := 300    -- :135
def cSignedToUnsigned : Nat := 250            -- :138
def cIntegerToFloat : Nat := 400              -- :141
def cIntegerToHalf : Nat := 500               -- :150
def cDefault : Nat := 500                     -- :156
def cGeneralConversion : Nat := 900           -- :162
def cExplicit : Nat := 90000                  -- :166
def cScalarToVector : Nat := 2                -- :172
def cScalarToMatrix : Nat := 10               -- :173

/-! ## Kind and rank (source/slang-core-module/slang-embedded-core-module-source.cpp:44-60, 76-157) -/

inductive Kind | signed | unsigned | float
  deriving DecidableEq, Repr

/-- `kBaseTypes[].conversionKind`. Note `bool` is classified Unsigned (:82-86). -/
def kind : Scalar → Kind
  | .bool | u8 | u16 | u32 | u64 => .unsigned
  | i8 | i16 | i32 | i64 => .signed
  | f16 | f32 | f64 => .float

/-- `kBaseTypes[].conversionRank`: Bool=0, Int8=1, Int16=2, Int32=3, IntPtr=4, Int64=5.
Floats reuse the integer ranks of the same width (half=Int16, float=Int32, double=Int64). -/
def rank : Scalar → Nat
  | .bool => 0
  | i8 | u8 => 1
  | i16 | u16 | f16 => 2
  | i32 | u32 | f32 => 3
  | i64 | u64 | f64 => 5

/-- `getBaseTypeConversionCost(toInfo, fromInfo)`,
slang-embedded-core-module-source.cpp:159-260. The IntPtr exemptions (:197-198, :206-207)
are vacuous here because intptr types are not modelled. -/
def cost (to fr : Scalar) : Nat :=
  if kind to = kind fr ∧ rank to = rank fr then cNone                         -- :163-168
  else if kind to = kind fr then                                               -- :171-179
    (if rank to > rank fr then cRankPromotion else cGeneralConversion)
  else if fr = .bool ∧ to = .i32 then cBoolToInt                               -- :181-184
  else if kind to = .signed ∧ kind fr = .unsigned ∧ rank to > rank fr then     -- :194-201
    cUnsignedToSignedPromotion
  else if kind to = .signed ∧ kind fr = .unsigned ∧ rank to = rank fr then     -- :203-210
    cSameSizeUnsignedToSigned
  else if kind to = .unsigned ∧ kind fr = .signed ∧ rank to ≥ rank fr then     -- :215-221
    cSignedToUnsigned
  else if kind to = .float ∧ rank to ≥ 3 ∧ rank fr ≥ 1 then cIntegerToFloat  -- :233-239
  else if kind to = .float ∧ rank to ≥ 2 ∧ rank fr ≥ 1 then cIntegerToHalf   -- :240-246
  else cGeneralConversion                                                      -- :250-258

/-- `SemanticsVisitor::canConvertImplicitly`, slang-check-conversion.cpp:3527-3533: used by
generic inference to pick a promotion type, *not* by ordinary coercion. -/
def canConvertImplicitly (c : Nat) : Bool := c < cGeneralConversion

/-! ## Diagnostics for `To y = x;` (slang-check-conversion.cpp:2935-3079) -/

inductive Verdict where
  | ok
  | warn (code : Nat)
  | error (code : Nat)
  deriving DecidableEq, Repr

def Verdict.toString : Verdict → String
  | .ok => "ok"
  | .warn c => s!"warn:{c}"
  | .error c => s!"error:{c}"

/-- Non-literal source. Identity needs no conversion (slang-check-conversion.cpp:1900-1916).
Otherwise: cost ≥ Explicit is error 30019 (:3013-3043); cost ≥ Default (500) is warning
30081 (:3047-3067); anything else is silent. -/
def varVerdict (to fr : Scalar) : Verdict :=
  if to = fr then .ok
  else
    let c := cost to fr
    if c ≥ cExplicit then .error 30019
    else if c ≥ cDefault then .warn 30081
    else .ok

/-! ## Literals -/

/-- The literals the harness uses: `1`, `1u`, `1ll` (spec expressions-literal.md:68-75) and
`1.0`, `1.0f`, `1.0h` (expressions-literal.md:216-229; unsuffixed is `float`). -/
inductive Lit where
  | int (v : Int) (ty : Scalar)
  | flt (ty : Scalar)
  deriving DecidableEq, Repr

def Lit.ty : Lit → Scalar
  | .int _ t => t
  | .flt t => t

/-- `getIntValueBitSize`, slang-check-impl.h:100-117: bits of |v| (sign not counted), min 1. -/
def intValueBitSize (v : Int) : Nat := max 1 (Nat.log2 v.natAbs + 1)

/-- `getMaximumTypeBitSize`, slang-check-conversion.cpp:1691-1717 (0 for bool and floats). -/
def maxTypeBitSize (s : Scalar) : Nat := if s.isInt then s.width else 0

/-- `isScalarIntegerType`, slang-check-decl.cpp:13493-13500: integers *and* bool. -/
def isScalarIntegerType (s : Scalar) : Bool := s.isInt || s == .bool

/-- `isIntValueInRangeOfType`, slang-check-decl.cpp:13531-13571 (unsigned types also accept -1;
half accepts [-2048, 2048]; bool and float/double accept nothing). -/
def inRange (v : Int) : Scalar → Bool
  | u8 => (0 ≤ v ∧ v ≤ 255) || v == -1
  | u16 => (0 ≤ v ∧ v ≤ 65535) || v == -1
  | u32 => (0 ≤ v ∧ v ≤ 4294967295) || v == -1
  | u64 => true
  | i8 => -128 ≤ v ∧ v ≤ 127
  | i16 => -32768 ≤ v ∧ v ≤ 32767
  | i32 => -2147483648 ≤ v ∧ v ≤ 2147483647
  | i64 => -9223372036854775808 ≤ v ∧ v ≤ 9223372036854775807
  | f16 => -2048 ≤ v ∧ v ≤ 2048
  | _ => false

/-- `getImplicitConversionCostWithKnownArg`, slang-check-conversion.cpp:1719-1762: an integer
literal whose magnitude fits the bit size of a scalar integer target has its cost replaced by
23/32/81 according to signedness. -/
def litCost (to : Scalar) (l : Lit) : Nat :=
  if to = l.ty then cNone
  else
    let base := cost to l.ty
    match l with
    | .int v ty =>
      if isScalarIntegerType to ∧ intValueBitSize v ≤ maxTypeBitSize to then
        if to.isSigned = ty.isSigned then cInRangeIntLit
        else if to.isSigned then cInRangeIntLitUnsignedToSigned
        else cInRangeIntLitSignedToUnsigned
      else base
    | .flt _ => base

/-- Overflow check, slang-check-conversion.cpp:2972-3011 (40016). Positive values compare the
magnitude bit size with the target width, so `int8_t x = 200;` is *not* an overflow. -/
def litOverflow (to : Scalar) : Lit → Bool
  | .int v _ =>
    let m := maxTypeBitSize to
    if m = 0 then false
    else if v < 0 then (if m < 64 then v < -((2:Int) ^ (m - 1)) else false)
    else decide (intValueBitSize v > m)
  | .flt _ => false

/-- Verdict for `To y = LIT;`. -/
def litVerdict (to : Scalar) (l : Lit) : Verdict :=
  if to = l.ty then .ok
  else
    let c := litCost to l
    if litOverflow to l then .warn 40016
    else if c ≥ cExplicit then .error 30019
    else if c ≥ cDefault then
      match l with
      | .int v _ =>
        if (isScalarIntegerType to || to == .f16) && inRange v to then .ok else .warn 30081
      | .flt _ => .warn 30081
    else .ok

/-! ## Common type of a builtin binary operator -/

/-- `unifyBaseType`, slang-check-expr.cpp:4817-4841. -/
def unify (a b : Scalar) : Scalar :=
  if a = b then a
  else if a = .bool then b
  else if b = .bool then a
  else if a.isFloat ∧ b.isFloat then (if a.width ≥ b.width then a else b)
  else if a.isFloat then a
  else if b.isFloat then b
  else if a.width ≠ b.width then (if a.width > b.width then a else b)
  else if a.isSigned then b else a

/-- `TryJoinTypes` on two scalars, slang-check-constraint.cpp:302-348: the side with the
strictly cheaper incoming conversion wins; on a tie the non-bool side wins; other ties fail. -/
def join (l r : Scalar) : Option Scalar :=
  if l = r then some l
  else
    let rToL := cost l r
    let lToR := cost r l
    if rToL > lToR then some r
    else if lToR > rToL then some l
    else if l = .bool then some r
    else if r = .bool then some l
    else none

/-! ## Operator result types -/

inductive BinOp | add | mul | div | rem | shl | lt | band | land
  deriving DecidableEq, Repr

def BinOp.sym : BinOp → String
  | .add => "+" | .mul => "*" | .div => "/" | .rem => "%" | .shl => "<<" | .lt => "<" | .band => "&" | .land => "&&"

def BinOp.all : List BinOp := [.add, .mul, .div, .rem, .shl, .lt, .band, .land]

/-- Result of an operator check: a type plus the diagnostics on the operands, or an error. -/
inductive OpResult where
  | ty (t : Scalar) (warns : List Nat)
  | error (code : Nat)
  deriving DecidableEq, Repr

/-- Warning emitted when the fast path coerces an operand (CoercionSite::Argument,
slang-check-expr.cpp:4889-4904 → slang-check-conversion.cpp:3047-3067). -/
def coerceWarn (to fr : Scalar) : List Nat :=
  (if to ≠ fr ∧ cost to fr ≥ cDefault then [30081] else []) ++
  -- `kBuiltinConversion_FloatToDouble` at an argument site warns 30082 unless the source is a
  -- floating-point literal (slang-check-conversion.cpp:3069-3078; the kind is attached to the
  -- double(float) initializer at core.meta.slang:1271-1274).
  (if to = .f64 ∧ fr = .f32 then [30082] else [])

/-- Builtin binary operator on two scalars, slang-check-expr.cpp:5060-5248 plus the
overload-resolution fallback for the cases the fast path declines (bool arithmetic, mixed
shifts), which resolves through the core-module generics (core.meta.slang:3210-3360):
* bitwise/shift with a floating-point operand: error 30xxx `BitwiseOperatorRequiresIntegerOperands`
  (slang-check-expr.cpp:5113-5124); the code is 39999 in the build we ran (harness-checked);
* shift: result is the left type (generic `L operator<<(L, R)`, core.meta.slang:3352-3356);
  a `bool` left operand is promoted to `int` by `_tryJoinTypeWithInterface`
  (slang-check-constraint.cpp:184-246, cheapest = bool→int at 120);
* `bool OP bool` for arithmetic / `<`: same promotion to `int`;
* otherwise the common type is `unify`, comparisons give `bool`. -/
def binResult (op : BinOp) (a b : Scalar) : OpResult :=
  let anyFloat := a.isFloat || b.isFloat
  match op with
  | .shl =>
    if anyFloat then .error 39999
    else .ty (if a = .bool then .i32 else a) []
  | .band =>
    if anyFloat then .error 39999
    else
      let c := unify a b
      .ty c (coerceWarn c a ++ coerceWarn c b)
  | .land =>
    -- Scalar `&&`/`||` become `LogicOperatorShortCircuitExpr`, which coerces each operand to
    -- `bool` and has type `bool` (slang-check-expr.cpp:5328-5384), whatever the operand types.
    .ty .bool (coerceWarn .bool a ++ coerceWarn .bool b)
  | .lt =>
    let c := unify a b
    .ty .bool (coerceWarn c a ++ coerceWarn c b)
  | _ =>
    let c := unify a b
    if c = .bool then .ty .i32 []
    else .ty c (coerceWarn c a ++ coerceWarn c b)

inductive UnOp | neg | bnot | lnot
  deriving DecidableEq, Repr

def UnOp.sym : UnOp → String
  | .neg => "-" | .bnot => "~" | .lnot => "!"

/-- Unary operators, slang-check-expr.cpp:4985-5058, with fallback to
`__prefix T operator!(T)` / `operator~(T)` for `T : ILogical` (core.meta.slang:3950-3962) and
`bool operator!(bool)` (generated from `intrinsicUnaryOps`,
slang-embedded-core-module-source.cpp:296-301). -/
def unResult (op : UnOp) (a : Scalar) : OpResult :=
  match op with
  | .neg => if a = .bool then .ty .i32 [] else .ty a []
  | .bnot => if a.isFloat then .error 39999 else .ty a []
  | .lnot => if a.isFloat then .ty .bool [30081] else .ty a []

/-- `c ? a : b`: `T operator?:(bool, T, T)` (core.meta.slang:1111) with `T = join a b`. -/
def selResult (a b : Scalar) : OpResult :=
  match join a b with
  | some t => .ty t (coerceWarn t a ++ coerceWarn t b)
  | none => .error 39999

/-! ## Overload resolution between `f(T1)` and `f(T2)` -/

inductive Pick | first | second | ambiguous
  deriving DecidableEq, Repr

/-- Applicable candidates are compared by `conversionCostSum` (slang-check-overload.cpp:2305);
two non-generic functions in the same scope with no `[OverloadRank]` then tie
(:2348-2416), which is reported as ambiguity (E39999). -/
def pickBy (c1 c2 : Nat) : Pick :=
  if c1 < c2 then .first else if c2 < c1 then .second else .ambiguous

def pickVar (s t1 t2 : Scalar) : Pick := pickBy (cost t1 s) (cost t2 s)
def pickLit (l : Lit) (t1 t2 : Scalar) : Pick := pickBy (litCost t1 l) (litCost t2 l)

/-! ## Vectors and matrices -/

inductive Shape where
  | scalar
  | vec (n : Nat)
  | mat (r c : Nat)
  deriving DecidableEq, Repr

/-- Shape part of `_coerce` for builtin numeric types (slang-check-conversion.cpp:2240-2400):
equal shapes convert element-wise with the element cost; scalar to vector adds 2
(:2322-2379), scalar to matrix adds 10; every other shape change is not an implicit
conversion (vector truncation and matrix/vector reshaping need a cast). -/
def shapeCost (to fr : Shape) : Option Nat :=
  if to = fr then some 0
  else match fr, to with
    | .scalar, .vec _ => some cScalarToVector
    | .scalar, .mat _ _ => some cScalarToMatrix
    | _, _ => none

/-- Scalar to matrix does not go through the element conversion: `matrix<T,R,C>` only has
`__init(T)` at cost 10 (core.meta.slang:2400-2402), floating-point matrices add `__init(int)` at
cost 410 and `__init(float)` at cost 10 (core.meta.slang:2594-2610), and `matrix<int16_t,R,C>`
adds `__init(int)` at cost 450 (core.meta.slang:2636-2642). Implicit conversions do not chain,
so every other scalar-to-matrix pair is an error. -/
def scalarToMatrixCost (to fr : Scalar) : Option Nat :=
  if to = fr then some cScalarToMatrix
  else if to.isFloat ∧ fr = .i32 then some (cIntegerToFloat + cScalarToMatrix)
  else if to.isFloat ∧ fr = .f32 then some cScalarToMatrix
  else if to = .i16 ∧ fr = .i32 then some 450
  else none

def compositeVerdict (toS : Shape) (to : Scalar) (frS : Shape) (fr : Scalar) : Verdict :=
  match frS, toS with
  | .scalar, .mat _ _ =>
    match scalarToMatrixCost to fr with
    | none => .error 30019
    | some c => if c ≥ cDefault then .warn 30081 else .ok
  | _, _ =>
    match shapeCost toS frS with
    | none => .error 30019
    | some _ => varVerdict to fr

end Slang.Conv.Impl

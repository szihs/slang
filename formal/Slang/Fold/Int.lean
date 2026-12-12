/-
Integer constant folding in the Slang compiler, transcribed from C++.

Compiler at `986e2f3d82`. Every compile-time integer evaluator in the compiler goes
through one library, `MathIntOps` (`source/core/slang-math-int-ops.{h,cpp}`):

* the front end, `BuiltinOperationIntVal::tryFoldImpl`
  (`source/slang/ast/slang-ast-val.cpp:2652`), through `tryEvaluateBuiltinOperation`
  (`slang-ast-val.cpp:2533`);
* IR SCCP, `SCCPContext::genEvalImpl` (`source/slang/ir-passes/slang-ir-sccp.cpp:860`)
  and the `eval*` functions after it (`slang-ir-sccp.cpp:985-1125`).

Each side wraps `MathIntOps` in its own way of storing the operands and the result
(`MathIntValue::constructFromValue` on the stored 64-bit value; `IRBuilder::getIntValue` on
the IR side, `ASTBuilder::getIntVal` on the AST side). Casts are not done by `MathIntOps`:
SCCP's `evalCast` stores the source value through `IRBuilder::getIntValue`, and the front end's
`TypeCastIntVal::tryFoldImpl` uses C++ casts. Both are transcribed here.

The C++ keeps every value in one 64-bit word (`uint64_t rawValue`, or `IRIntegerValue =
int64_t`). We model that word as `BitVec 64`. C++ unsigned arithmetic on `uint64_t` is
arithmetic modulo 2^64, which is what `BitVec 64` does, and the casts between `int64_t` and
`uint64_t` keep the bits (C++20). The 128-bit helper `Int128` is a pair of 64-bit words, as
in the C++.

The reference semantics are in `Slang/Fold/Ref.lean`.
-/
import Slang.BvDecide

namespace Slang.Fold

/-! ## `MathIntType` (`slang-math-int-ops.h:15-51`, `.cpp:10-22`) -/

structure MType where
  width : Nat
  signed : Bool
deriving DecidableEq, Repr

namespace MType
abbrev bool : MType := ⟨1, false⟩
abbrev i8 : MType := ⟨8, true⟩
abbrev i16 : MType := ⟨16, true⟩
abbrev i32 : MType := ⟨32, true⟩
abbrev i64 : MType := ⟨64, true⟩
abbrev u8 : MType := ⟨8, false⟩
abbrev u16 : MType := ⟨16, false⟩
abbrev u32 : MType := ⟨32, false⟩
abbrev u64 : MType := ⟨64, false⟩
end MType

/-- The eight integer types of the task. `bool` is handled separately. -/
def intTypes : List MType :=
  [.i8, .i16, .i32, .i64, .u8, .u16, .u32, .u64]

/-! ## `MathIntValue` (`slang-math-int-ops.h:56-140`) -/

/-- `MathIntValue::normalize` (`slang-math-int-ops.cpp:190-219`): for widths 1..63, shift the
value left by `64 - width` and back, arithmetically for a signed type and logically otherwise.
Width 0 stores 0; width 64 keeps the word. -/
def normalize (ty : MType) (r : BitVec 64) : BitVec 64 :=
  if ty.width = 0 then 0
  else if ty.width ≤ 63 then
    if ty.signed then (r <<< (64 - ty.width)).sshiftRight (64 - ty.width)
    else (r <<< (64 - ty.width)) >>> (64 - ty.width)
  else r

structure MVal where
  raw : BitVec 64
  ty : MType

/-- `MathIntValue::constructFromValue(type, v)` for a 64-bit `v` (`slang-math-int-ops.h:90-112`).
An `int64_t` argument is sign-extended to 64 bits, which keeps its bits; a `uint64_t` argument
is used as is. Either way the word is the 64-bit pattern of `v`, then normalized. -/
def MVal.mk' (ty : MType) (v : BitVec 64) : MVal := ⟨normalize ty v, ty⟩

/-- `MathIntValue::isNegative` (`slang-math-int-ops.h:122`): signed and `(int64_t)raw < 0`. -/
def MVal.isNeg (v : MVal) : Bool := v.ty.signed && v.raw.msb

structure MRes where
  value : MVal
  overflow : Bool := false
  targetDefined : Bool := false
  undefined : Bool := false

/-- `MathIntOps::constructResult` (`slang-math-int-ops.h:207-215`). -/
def mkRes (ty : MType) (v : BitVec 64) (ov td ud : Bool := false) : MRes :=
  ⟨MVal.mk' ty v, ov, td, ud⟩

def boolRes (b : Bool) : MRes := mkRes MType.bool (if b then 1 else 0)

/-! ## The 128-bit helper (`slang-math-int-ops.cpp:65-186`) -/

structure I128 where
  hi : BitVec 64
  lo : BitVec 64

/-- `extendToI128(int64_t)` (`slang-math-int-ops.cpp:76-80`). -/
def extS (a : BitVec 64) : I128 := ⟨if a.msb then BitVec.allOnes 64 else 0, a⟩
/-- `extendToI128(uint64_t)` (`slang-math-int-ops.cpp:82-85`). -/
def extU (a : BitVec 64) : I128 := ⟨0, a⟩
/-- `extendToI128(MathIntValue)` (`slang-math-int-ops.cpp:90-96`). -/
def extV (a : MVal) : I128 := ⟨if a.ty.signed then (extS a.raw).hi else 0, a.raw⟩

/-- `addI128` (`slang-math-int-ops.cpp:98-110`). The conditional carry `++ret.hi` is written
inside the `hi` field. -/
def addI128 (a b : I128) : I128 :=
  let hi := a.hi + b.hi
  let lo := a.lo + b.lo
  ⟨if lo.ult a.lo then hi + 1 else hi, lo⟩

/-- `subI128` (`slang-math-int-ops.cpp:112-124`), with the borrow `--ret.hi` inside `hi`. -/
def subI128 (a b : I128) : I128 :=
  let hi := a.hi - b.hi
  let lo := a.lo - b.lo
  ⟨if a.lo.ult b.lo then hi - 1 else hi, lo⟩

def negI128 (a : I128) : I128 := subI128 ⟨0, 0⟩ a

inductive Order | lt | eq | gt
deriving DecidableEq, Repr

/-- `compareI128` (`slang-math-int-ops.cpp:162-173`): the sign of `a - b` modulo 2^128. -/
def cmpI128 (a b : I128) : Order :=
  let t := subI128 a b
  if t.hi.msb then .lt else if t.hi == 0 && t.lo == 0 then .eq else .gt

/-- `getMinForType` (`slang-math-int-ops.cpp:28-36`), as an `int64_t` bit pattern. -/
def minFor (ty : MType) : BitVec 64 :=
  if ty.width > 0 && ty.signed then (BitVec.intMin 64).sshiftRight (64 - ty.width) else 0

/-- `getMaxForType` (`slang-math-int-ops.cpp:38-51`), as a `uint64_t`. -/
def maxFor (ty : MType) : BitVec 64 :=
  if ty.width > 0 && ty.signed then ((1 : BitVec 64) <<< (ty.width - 1)) - 1
  else if ty.width = 64 then BitVec.allOnes 64
  else ((1 : BitVec 64) <<< (ty.width % 64)) - 1

/-- `compareI128 == LhsLessThanRhs`, the test in `valueInRange`. -/
def cmpLt (a b : I128) : Bool := (subI128 a b).hi.msb
/-- `compareI128 == LhsGreaterThanRhs`. -/
def cmpGt (a b : I128) : Bool :=
  let t := subI128 a b
  !t.hi.msb && !(t.hi == 0 && t.lo == 0)

theorem cmpI128_lt (a b : I128) : (cmpI128 a b == .lt) = cmpLt a b := by
  unfold cmpI128 cmpLt; dsimp only
  generalize (subI128 a b).hi.msb = p; generalize ((subI128 a b).hi == 0 && (subI128 a b).lo == 0) = q
  cases p <;> cases q <;> rfl
theorem cmpI128_gt (a b : I128) : (cmpI128 a b == .gt) = cmpGt a b := by
  unfold cmpI128 cmpGt; dsimp only
  generalize (subI128 a b).hi.msb = p; generalize ((subI128 a b).hi == 0 && (subI128 a b).lo == 0) = q
  cases p <;> cases q <;> rfl

/-- `valueInRange` (`slang-math-int-ops.cpp:175-186`). The minimum is extended as an
`int64_t`, the maximum as a `uint64_t`. -/
def inRangeC (ty : MType) (a : I128) : Bool :=
  !(cmpI128 a (extS (minFor ty)) == .lt) && !(cmpI128 a (extU (maxFor ty)) == .gt)

/-- `inRangeC` with the comparisons read through `cmpLt`/`cmpGt`. -/
def inRange (ty : MType) (a : I128) : Bool :=
  !cmpLt a (extS (minFor ty)) && !cmpGt a (extU (maxFor ty))

theorem inRangeC_eq (ty : MType) (a : I128) : inRangeC ty a = inRange ty a := by
  simp only [inRangeC, inRange, cmpI128_lt, cmpI128_gt]

/-- `determineOrder` (`slang-math-int-ops.cpp:138-160`). -/
def order (a b : MVal) : Order :=
  if a.isNeg && !b.isNeg then .lt
  else if !a.isNeg && b.isNeg then .gt
  else if a.raw.ult b.raw then .lt
  else if b.raw.ult a.raw then .gt
  else .eq

/-- `determineOrder(a, b) == LhsLessThanRhs`, and the other two outcomes. -/
def ordLt (a b : MVal) : Bool :=
  (a.isNeg && !b.isNeg) || (!(!a.isNeg && b.isNeg) && a.raw.ult b.raw)
def ordGt (a b : MVal) : Bool :=
  !(a.isNeg && !b.isNeg) && ((!a.isNeg && b.isNeg) || (!a.raw.ult b.raw && b.raw.ult a.raw))
def ordEq (a b : MVal) : Bool := !ordLt a b && !ordGt a b

theorem order_lt (a b : MVal) : (order a b == .lt) = ordLt a b := by
  unfold order ordLt
  generalize a.isNeg = p; generalize b.isNeg = q
  generalize a.raw.ult b.raw = r; generalize b.raw.ult a.raw = u
  cases p <;> cases q <;> cases r <;> cases u <;> rfl
theorem order_gt (a b : MVal) : (order a b == .gt) = ordGt a b := by
  unfold order ordGt
  generalize a.isNeg = p; generalize b.isNeg = q
  generalize a.raw.ult b.raw = r; generalize b.raw.ult a.raw = u
  cases p <;> cases q <;> cases r <;> cases u <;> rfl
theorem order_eq (a b : MVal) : (order a b == .eq) = ordEq a b := by
  unfold order ordEq ordLt ordGt
  generalize a.isNeg = p; generalize b.isNeg = q
  generalize a.raw.ult b.raw = r; generalize b.raw.ult a.raw = u
  cases p <;> cases q <;> cases r <;> cases u <;> rfl

/-! ## `MathIntOps` (`slang-math-int-ops.cpp:300-608`)

The comparisons use `ordLt`/`ordGt`/`ordEq` and the range test uses `inRange`; the theorems
above show these equal the enum-valued transcriptions. `mul`, `div` and `rem` return early in
the C++; `mulC`, `divC`, `remC` transcribe that literally, and `mul`, `div`, `rem` compute each
field of the result with its own conditional, which `mul_eq`, `div_eq`, `rem_eq` show equal. -/

namespace Ops

/-- `MathIntOps::cast` (`:300-307`). -/
def cast (t : MType) (a : MVal) : MRes :=
  mkRes t a.raw (ov := !inRange t (extV a))

def compEql (a b : MVal) : MRes := boolRes (ordEq a b)
def compNeq (a b : MVal) : MRes := boolRes (!ordEq a b)
def compGeq (a b : MVal) : MRes := boolRes (!ordLt a b)
def compLeq (a b : MVal) : MRes := boolRes (!ordGt a b)
def compGreater (a b : MVal) : MRes := boolRes (ordGt a b)
def compLess (a b : MVal) : MRes := boolRes (ordLt a b)

/-- `MathIntOps::add` (`:344-355`). -/
def add (t : MType) (a b : MVal) : MRes :=
  let r := addI128 (extV a) (extV b)
  mkRes t r.lo (ov := !inRange t r)

/-- `MathIntOps::sub` (`:357-368`). -/
def sub (t : MType) (a b : MVal) : MRes :=
  let r := subI128 (extV a) (extV b)
  mkRes t r.lo (ov := !inRange t r)

/-- `getMagnitude` (`:372-375`); `negU64` (`:58-63`) is `0 - a` on `uint64_t`. -/
def mag (v : MVal) : BitVec 64 := if v.isNeg then 0 - v.raw else v.raw

/-- `MathIntOps::mul` (`:377-401`), literally. -/
def mulC (t : MType) (a b : MVal) : MRes :=
  if a.raw == 0 || b.raw == 0 then mkRes t 0
  else
    let isResNeg := a.isNeg != b.isNeg
    let maxMag := if isResNeg then 0 - minFor t else maxFor t
    let ov := (maxMag / mag b).ult (mag a)
    mkRes t (a.raw * b.raw) (ov := ov)

def mul (t : MType) (a b : MVal) : MRes :=
  let z := a.raw == 0 || b.raw == 0
  let maxMag := if a.isNeg != b.isNeg then 0 - minFor t else maxFor t
  mkRes t (if z then 0 else a.raw * b.raw) (ov := !z && (maxMag / mag b).ult (mag a))

theorem mul_eq (t : MType) (a b : MVal) : mulC t a b = mul t a b := by
  unfold mulC mul
  generalize (a.raw == 0) = p; generalize (b.raw == 0) = q
  cases p <;> cases q <;> simp

/-- The quotient of `MathIntOps::div` for a nonzero divisor (`:417-445`), the four sign cases. -/
def divQ (a b : MVal) : BitVec 64 :=
  if a.isNeg && b.isNeg then (0 - a.raw) / (0 - b.raw)
  else if a.isNeg && !b.isNeg then (negI128 (extU ((0 - a.raw) / b.raw))).lo
  else if !a.isNeg && b.isNeg then (negI128 (extU (a.raw / (0 - b.raw)))).lo
  else a.raw / b.raw

/-- The `overflow` of `MathIntOps::div` for a nonzero divisor (`:417-445`). -/
def divOv (t : MType) (a b : MVal) : Bool :=
  if a.isNeg && b.isNeg then !inRange t (extU ((0 - a.raw) / (0 - b.raw)))
  else if a.isNeg && !b.isNeg then !inRange t (negI128 (extU ((0 - a.raw) / b.raw)))
  else if !a.isNeg && b.isNeg then !inRange t (negI128 (extU (a.raw / (0 - b.raw))))
  else !inRange t (extU (a.raw / b.raw))

/-- `MathIntOps::div` (`:403-455`), literally: division by 0 returns the type's maximum with
`Undefined`; an out-of-range quotient sets `Overflow` and `TargetDefined`. -/
def divC (t : MType) (a b : MVal) : MRes :=
  if b.raw == 0 then mkRes t (maxFor t) (ud := true)
  else
    if a.isNeg && b.isNeg then
      let r := (0 - a.raw) / (0 - b.raw)
      let ov := !inRange t (extU r)
      mkRes t r (ov := ov) (td := ov)
    else if a.isNeg && !b.isNeg then
      let r := negI128 (extU ((0 - a.raw) / b.raw))
      let ov := !inRange t r
      mkRes t r.lo (ov := ov) (td := ov)
    else if !a.isNeg && b.isNeg then
      let r := negI128 (extU (a.raw / (0 - b.raw)))
      let ov := !inRange t r
      mkRes t r.lo (ov := ov) (td := ov)
    else
      let r := a.raw / b.raw
      let ov := !inRange t (extU r)
      mkRes t r (ov := ov) (td := ov)

def div (t : MType) (a b : MVal) : MRes :=
  let z := b.raw == 0
  mkRes t (if z then maxFor t else divQ a b) (ov := !z && divOv t a b)
    (td := !z && divOv t a b) (ud := z)

theorem div_eq (t : MType) (a b : MVal) : divC t a b = div t a b := by
  unfold divC div divQ divOv
  generalize (b.raw == 0) = z; generalize a.isNeg = p; generalize b.isNeg = q
  cases z <;> cases p <;> cases q <;> simp

/-- `MathIntOps::rem` (`:457-502`), literally. The remainder takes the sign of `a`;
`TargetDefined` is copied from `div` with the same arguments. -/
def remC (t : MType) (a b : MVal) : MRes :=
  if b.raw == 0 then mkRes t 0 (ud := true)
  else
    let dividend := if a.isNeg then 0 - a.raw else a.raw
    let divisor := if b.isNeg then 0 - b.raw else b.raw
    let r0 := extU (dividend % divisor)
    let r := if a.isNeg then negI128 r0 else r0
    mkRes t r.lo (ov := !inRange t r) (td := (divC t a b).targetDefined)

/-- The remainder word of `remC` for a nonzero divisor. -/
def remR (a b : MVal) : I128 :=
  let r0 := extU ((if a.isNeg then 0 - a.raw else a.raw) % (if b.isNeg then 0 - b.raw else b.raw))
  ⟨if a.isNeg then (negI128 r0).hi else r0.hi, if a.isNeg then (negI128 r0).lo else r0.lo⟩

def rem (t : MType) (a b : MVal) : MRes :=
  let z := b.raw == 0
  mkRes t (if z then 0 else (remR a b).lo) (ov := !z && !inRange t (remR a b))
    (td := !z && divOv t a b) (ud := z)

theorem rem_eq (t : MType) (a b : MVal) : remC t a b = rem t a b := by
  unfold remC rem remR
  rw [div_eq]; unfold div
  generalize (b.raw == 0) = z; generalize a.isNeg = p
  cases z <;> cases p <;> simp [mkRes]

/-- `MathIntOps::neg` (`:504-512`). -/
def neg (t : MType) (a : MVal) : MRes :=
  let r := negI128 (extV a)
  mkRes t r.lo (ov := !inRange t r)

def bitAnd (t : MType) (a b : MVal) : MRes := mkRes t (a.raw &&& b.raw)
def bitOr (t : MType) (a b : MVal) : MRes := mkRes t (a.raw ||| b.raw)
def bitXor (t : MType) (a b : MVal) : MRes := mkRes t (a.raw ^^^ b.raw)
def bitNot (t : MType) (a : MVal) : MRes := mkRes t (~~~a.raw)

/-- `MathIntOps::lsh` (`:546-559`): the count is the operand's stored word read as
`uint64_t`; it is target-defined when not less than the width, and is reduced modulo the
width. -/
def lsh (t : MType) (a b : MVal) : MRes :=
  let td := !(b.raw.ult (BitVec.ofNat 64 t.width))
  let sh := b.raw % BitVec.ofNat 64 t.width
  mkRes t (a.raw <<< sh) (td := td)

/-- `MathIntOps::rsh` (`:561-580`): arithmetic when the left operand's type is signed. -/
def rsh (t : MType) (a b : MVal) : MRes :=
  let td := !(b.raw.ult (BitVec.ofNat 64 t.width))
  let sh := b.raw % BitVec.ofNat 64 t.width
  let v := if a.ty.signed then a.raw.sshiftRight' sh else a.raw >>> sh
  mkRes t v (td := td)

def logicalNot (a : MVal) : MRes := boolRes (a.raw == 0)
def logicalOr (a b : MVal) : MRes := boolRes (a.raw != 0 || b.raw != 0)
def logicalAnd (a b : MVal) : MRes := boolRes (a.raw != 0 && b.raw != 0)

end Ops

/-! ## Storing a constant

`IRBuilder::getIntValue(type, v)` (`source/slang/ir/slang-ir.cpp:2530-2565`) truncates `v`
with a C++ `static_cast` to the type; 64-bit and pointer-sized types keep the word, `bool`
stores `v != 0`. -/

def irIntLit (t : MType) (v : BitVec 64) : BitVec 64 :=
  if t = .i8 then (v.setWidth 8).signExtend 64
  else if t = .i16 then (v.setWidth 16).signExtend 64
  else if t = .i32 then (v.setWidth 32).signExtend 64
  else if t = .u8 then (v.setWidth 8).setWidth 64
  else if t = .u16 then (v.setWidth 16).setWidth 64
  else if t = .u32 then (v.setWidth 32).setWidth 64
  else if t = .bool then (if v != 0 then 1 else 0)
  else v

/-! ## The binary and unary operators folded by both front end and SCCP -/

inductive BinOp
  | add | sub | mul | div | rem | shl | shr | band | bor | bxor
  | eq | ne | lt | le | gt | ge | land | lor
deriving DecidableEq, Repr, Inhabited

inductive UnOp | neg | bnot | lnot
deriving DecidableEq, Repr, Inhabited

def BinOp.isCompare : BinOp → Bool
  | .eq | .ne | .lt | .le | .gt | .ge | .land | .lor => true
  | _ => false

/-- The `MathIntOps` function that both folders call for `op`: SCCP in
`slang-ir-sccp.cpp:985-1125`, the front end in `tryEvaluateBuiltinOperation`
(`slang-ast-val.cpp:2571-2645`). Comparisons and `&&`/`||` have a `bool` result. -/
def applyBin (op : BinOp) (t : MType) (a b : MVal) : MRes :=
  match op with
  | .add => Ops.add t a b | .sub => Ops.sub t a b | .mul => Ops.mul t a b
  | .div => Ops.div t a b | .rem => Ops.rem t a b
  | .shl => Ops.lsh t a b | .shr => Ops.rsh t a b
  | .band => Ops.bitAnd t a b | .bor => Ops.bitOr t a b | .bxor => Ops.bitXor t a b
  | .eq => Ops.compEql a b | .ne => Ops.compNeq a b
  | .lt => Ops.compLess a b | .le => Ops.compLeq a b
  | .gt => Ops.compGreater a b | .ge => Ops.compGeq a b
  | .land => Ops.logicalAnd a b | .lor => Ops.logicalOr a b

def applyUn (op : UnOp) (t : MType) (a : MVal) : MRes :=
  match op with
  | .neg => Ops.neg t a | .bnot => Ops.bitNot t a | .lnot => Ops.logicalNot a

def BinOp.isDivRem : BinOp → Bool
  | .div | .rem => true
  | _ => false

/-- The result type of `-`, `~`, `!` on an operand of type `t`. -/
def UnOp.resultType : UnOp → MType → MType
  | .lnot, _ => .bool
  | _, t => t

/-- The result type of `op` on operands of type `t`. -/
def BinOp.resultType (op : BinOp) (t : MType) : MType := if op.isCompare then .bool else t

/-- Whether SCCP folds a binary integer operation whose operands are the IR literals `x : t`
and `y : ct` (`ct` is the type of the right operand; it differs from `t` only for shifts).

* `isIntegerZeroDivisor` (`slang-ir-sccp.cpp:770-776`) stops `/` and `%` by a zero literal
  before evaluation (`:1327-1353`); the result is `Any` and E30002 is reported.
* Comparisons go through `evalComparisonImpl` (`:943-983`), which always folds.
* The others go through `genEvalImpl` (`:860-941`), which folds unless `TargetDefined` is set
  (then E30005 is reported). -/
def sccpBinFolds (op : BinOp) (t ct : MType) (x y : BitVec 64) : Bool :=
  let r := applyBin op (op.resultType t) (MVal.mk' t x) (MVal.mk' ct y)
  !(op.isDivRem && y == 0) &&
    (op.isCompare || !r.targetDefined)

/-- The literal SCCP stores when it folds: `getBoolValue(!res.value.isZero())` for a
comparison (`:977-979`), else `getIntValue(type, res.value.getSignedValue())` (`:913`). -/
def sccpBinVal (op : BinOp) (t ct : MType) (x y : BitVec 64) : BitVec 64 :=
  let rt := op.resultType t
  let r := applyBin op rt (MVal.mk' t x) (MVal.mk' ct y)
  if op.isCompare then (if r.value.raw == 0 then 0 else 1) else irIntLit rt r.value.raw

def sccpBin (op : BinOp) (t ct : MType) (x y : BitVec 64) : Option (BitVec 64) :=
  if sccpBinFolds op t ct x y then some (sccpBinVal op t ct x y) else none

def sccpUnFolds (op : UnOp) (t : MType) (x : BitVec 64) : Bool :=
  let rt := op.resultType t
  !(applyUn op rt (MVal.mk' t x)).targetDefined

def sccpUnVal (op : UnOp) (t : MType) (x : BitVec 64) : BitVec 64 :=
  let rt := op.resultType t
  irIntLit rt (applyUn op rt (MVal.mk' t x)).value.raw

/-- Whether the front end folds, `BuiltinOperationIntVal::tryFoldImpl`
(`slang-ast-val.cpp:2652-2720`): not when `Undefined` (division by zero, E30002) or
`TargetDefined` (E30005) is set. The operands are `ConstantIntVal`s read with
`MathIntValue::constructFromValue` in their own types (`slang-ast-val.cpp:2541-2556`). -/
def frontBinFolds (op : BinOp) (t ct : MType) (x y : BitVec 64) : Bool :=
  let r := applyBin op (op.resultType t) (MVal.mk' t x) (MVal.mk' ct y)
  !r.undefined && !r.targetDefined

/-- The constant the front end makes: `getIntVal(resultType, res.value.getSignedValue())`,
which stores the word unchanged (`slang-ast-builder.h:454-466`). -/
def frontBinVal (op : BinOp) (t ct : MType) (x y : BitVec 64) : BitVec 64 :=
  (applyBin op (op.resultType t) (MVal.mk' t x) (MVal.mk' ct y)).value.raw

def frontUnFolds (op : UnOp) (t : MType) (x : BitVec 64) : Bool :=
  let rt := op.resultType t
  let r := applyUn op rt (MVal.mk' t x)
  !r.undefined && !r.targetDefined

def frontUnVal (op : UnOp) (t : MType) (x : BitVec 64) : BitVec 64 :=
  let rt := op.resultType t
  (applyUn op rt (MVal.mk' t x)).value.raw

/-! ## Integer-to-integer casts -/

/-- SCCP `evalCast` from an integer or bool literal to an integer type
(`slang-ir-sccp.cpp:464-469`): `getIntValue(type, intVal)`. To `bool`
(`slang-ir-sccp.cpp:510-515`): `getBoolValue(intVal != 0)`. -/
def sccpCast (dst : MType) (x : BitVec 64) : BitVec 64 := irIntLit dst x

/-- Front end, `TypeCastIntVal::tryFoldImpl`'s `convertValue` (`slang-ast-val.cpp:2133-2172`):
a C++ cast of the stored value to the target type, read back as `IntegerLiteralValue`. -/
def frontCast (dst : MType) (x : BitVec 64) : BitVec 64 :=
  if dst = .i32 then (x.setWidth 32).signExtend 64
  else if dst = .u32 then (x.setWidth 32).setWidth 64
  else if dst = .i16 then (x.setWidth 16).signExtend 64
  else if dst = .u16 then (x.setWidth 16).setWidth 64
  else if dst = .i8 then (x.setWidth 8).signExtend 64
  else if dst = .u8 then (x.setWidth 8).setWidth 64
  else if dst = .bool then (if x != 0 then 1 else 0)
  else x

/-! ## IR peephole rewrites on integers (`slang-ir-peephole.cpp:234-362`)

`tryOptimizeArithmeticInst` sets `allowUnsafeOptimizations` for every integral type
(`:236-238`), so on integers all rewrites below apply. `isZero`/`isOne`
(`source/slang/ir/slang-ir-util.cpp:2481-2540`) match literal operands. -/

inductive Peep
  | addZeroL | addZeroR | subZeroR | subSelf | mulOneL | mulOneR | mulZeroL | mulZeroR
  | divZeroL | divOneR
deriving DecidableEq, Repr

/-! ## The bytecode VM (`source/slang/slang-vm-inst-impl.cpp:18-140`)

The VM applies the C++ operator to operands of the IR type (`binaryArithmeticInstHandler`,
`:226-277`). We transcribe each with the value of the C++ expression under C++20, where
conversions to a narrower or unsigned type are modulo 2^width. Signed overflow of `int` and
`int64_t` in `+`, `-`, `*` and unary `-` is undefined behaviour in C++; the model takes the
wrapped value, which is what the build's compiler produces in practice (checked by the
differential run, not proved). -/

namespace VM

/-- `DivScalarFunc` (`:74-86`): `MIN / -1` gives `MIN`, otherwise C++ `/` (truncating). -/
def div (signed : Bool) {w : Nat} (a b : BitVec w) : BitVec w :=
  if signed then (if a == BitVec.intMin w && b == BitVec.allOnes w then a else a.sdiv b)
  else a / b

/-- `scalarMod` (`:120-127`): `MIN % -1` gives 0, otherwise C++ `%` (sign of the dividend). -/
def rem (signed : Bool) {w : Nat} (a b : BitVec w) : BitVec w :=
  if signed then (if a == BitVec.intMin w && b == BitVec.allOnes w then 0 else a.srem b)
  else a % b

/-- `maskShiftCount` (`:66-71`): `uint64_t(count) & (width - 1)`. `count` is first converted to
`uint64_t`, which sign-extends a signed count.

What the source does is narrower than this definition: `binaryArithmeticIntInstHandler`
(`:288-318`) instantiates `binaryArithmeticInstHandler<Func, T>` (`:192`) with one type, so
`T2 = T1` and the count operand is *read as the left operand's type*, whatever its own type
(the emitter tags the instruction with operand 0's type only, `slang-emit-vm.cpp:668`). For a
scalar on a little-endian host the low `min(w, cw)` bits of the count are the bits read, and
the mask keeps at most 6 of them, so the value equals this definition. The over-read itself is
not modelled: it reads past a narrower count (a VM bounds failure when the count is the last
constant), and for vectors it indexes the count with the left operand's stride, which gives
wrong lanes. Both are reproduced on slangi; see the report. -/
def maskCount (w : Nat) (countSigned : Bool) {cw : Nat} (c : BitVec cw) : BitVec 64 :=
  (if countSigned then c.signExtend 64 else c.setWidth 64) &&& BitVec.ofNat 64 (w - 1)

/-- `ShlScalarFunc` (`:88-103`): the left operand shifted as unsigned by the masked count. -/
def shl {w cw : Nat} (countSigned : Bool) (a : BitVec w) (c : BitVec cw) : BitVec w :=
  a <<< maskCount w countSigned c

/-- `ShrScalarFunc` (`:105-117`): C++ `>>` by the masked count, arithmetic for signed. -/
def shr (signed : Bool) {w cw : Nat} (countSigned : Bool) (a : BitVec w) (c : BitVec cw) :
    BitVec w :=
  if signed then a.sshiftRight' (maskCount w countSigned c) else a >>> maskCount w countSigned c

/-- The VM's integer-to-`bool` conversion. `getExtCode` maps `bool` to a 32-bit signed integer
(`slang-emit-vm.cpp:538-541`), `IntCast` goes through `emitCast` (`:675-686`, `:1083`), and
`castHandler<int32_t, From, n>` (`slang-vm-inst-impl.cpp:965-975`) does
`static_cast<int32_t>(src)`. So the stored "bool" is the low 32 bits of the source, not
`src != 0`. `JumpIf` (`slang-vm-inst-impl.cpp:626-639`) then branches on those 32 bits. -/
def castToBool {w : Nat} (signed : Bool) (a : BitVec w) : BitVec 32 :=
  if signed then (a.signExtend 64).setWidth 32 else (a.setWidth 64).setWidth 32

end VM

end Slang.Fold

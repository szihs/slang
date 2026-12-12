/-
Reference semantics for integer operations: two's-complement arithmetic at the type's width.

Sources:
* SPIR-V Unified Specification 1.6, section 3.52.13 "Arithmetic Instructions" and 3.52.14
  "Bit Instructions" and 3.52.11 "Conversion Instructions":
  - `OpIAdd`, `OpISub`, `OpIMul`, `OpSNegate`: result modulo 2^width ("The resulting value
    equals the low-order N bits of the correct result R").
  - `OpUDiv`, `OpUMod`: undefined if the divisor is 0.
  - `OpSDiv`, `OpSRem`: undefined if the divisor is 0, or if it is -1 and the dividend is
    the minimum representable value. `OpSRem`'s result takes the sign of the dividend
    (Slang's `%` on signed integers lowers to `OpSRem`).
  - `OpShiftLeftLogical`, `OpShiftRightLogical`, `OpShiftRightArithmetic`: "Shift is consumed
    as an unsigned integer"; the result is undefined if Shift is greater than or equal to the
    bit width of the components of Base.
  - `OpUConvert`/`OpSConvert`: truncate, or zero- / sign-extend according to the source.
* Slang language reference (`docs/user-guide`; `MathIntOps` doc comment,
  `source/core/slang-math-int-ops.h:146-165`, states the same rules as the language intent):
  signed overflow wraps, `MIN / -1`, `MIN % -1` and out-of-range shift counts are
  target-defined, division by zero is undefined.

`none` means "undefined or target-defined: any result is allowed".
Values travel as the 64-bit word that both folders store (`lit`): the value at the type's
width, sign-extended for a signed type and zero-extended otherwise.
-/
import Slang.Fold.Int

namespace Slang.Fold

/-- The 64-bit word that stores a value of type `t`. -/
def ext (t : MType) (r : BitVec t.width) : BitVec 64 :=
  if t.signed then r.signExtend 64 else r.setWidth 64

/-- The canonical stored word of the value `x` truncated to `t`. -/
def lit (t : MType) (x : BitVec 64) : BitVec 64 := ext t (x.setWidth t.width)

def b2w (b : Bool) : BitVec 64 := if b then 1 else 0

/-- Reference value of a binary operation on `x : t` and `y : ct` (`ct` is the shift-count
type). Meaningful only where `refBinDef` holds. -/
def refBinVal (op : BinOp) (t ct : MType) (x y : BitVec 64) : BitVec 64 :=
  let a := x.setWidth t.width
  let b := y.setWidth t.width
  let cnt := y.setWidth ct.width
  match op with
  | .add => ext t (a + b)
  | .sub => ext t (a - b)
  | .mul => ext t (a * b)
  | .div => ext t (if t.signed then a.sdiv b else a / b)
  | .rem => ext t (if t.signed then a.srem b else a % b)
  | .shl => ext t (a <<< cnt)
  | .shr => ext t (if t.signed then a.sshiftRight' cnt else a >>> cnt)
  | .band => ext t (a &&& b)
  | .bor => ext t (a ||| b)
  | .bxor => ext t (a ^^^ b)
  | .eq => b2w (a == b)
  | .ne => b2w (a != b)
  | .lt => b2w (if t.signed then a.slt b else a.ult b)
  | .le => b2w (if t.signed then a.sle b else a.ule b)
  | .gt => b2w (if t.signed then b.slt a else b.ult a)
  | .ge => b2w (if t.signed then b.sle a else b.ule a)
  | .land => b2w (a != 0 && b != 0)
  | .lor => b2w (a != 0 || b != 0)

/-- Where the reference defines a result. Division and remainder: divisor nonzero, and not
signed `MIN` by `-1`. Shifts: the count, read as unsigned (SPIR-V reads it as unsigned, so a
negative count is a huge one), is less than the width. -/
def refBinDef (op : BinOp) (t ct : MType) (x y : BitVec 64) : Bool :=
  let a := x.setWidth t.width
  let b := y.setWidth t.width
  let cntOk := ((y.setWidth ct.width).setWidth 64).ult (BitVec.ofNat 64 t.width)
  let minDivNeg1 := t.signed && a == BitVec.intMin _ && b == BitVec.allOnes _
  match op with
  | .div | .rem => !(b == 0 || minDivNeg1)
  | .shl | .shr => cntOk
  | _ => true

/-- The reference: `none` is "undefined or target-defined, any result allowed". -/
def refBin (op : BinOp) (t ct : MType) (x y : BitVec 64) : Option (BitVec 64) :=
  if refBinDef op t ct x y then some (refBinVal op t ct x y) else none

def refUnVal (op : UnOp) (t : MType) (x : BitVec 64) : BitVec 64 :=
  let a := x.setWidth t.width
  match op with
  | .neg => ext t (-a)
  | .bnot => ext t (~~~a)
  | .lnot => b2w (a == 0)

/-- `OpUConvert` / `OpSConvert` (SPIR-V 3.52.11), and C's conversion rule: truncate when
narrowing, extend by the source's signedness when widening. To `bool`: nonzero is true. -/
def refCast (s d : MType) (x : BitVec 64) : BitVec 64 :=
  let a := x.setWidth s.width
  if d = .bool then b2w (a != 0)
  else
    let v : BitVec 64 := if s.signed then a.signExtend 64 else a.setWidth 64
    lit d v

end Slang.Fold

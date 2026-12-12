import Slang.Float.IEEE

/-
A model of how SCCP folds floating-point instructions
(`source/slang/ir-passes/slang-ir-sccp.cpp`).

An `IRFloatLit` holds its value as a C++ `double` (`IRConstant::value.floatVal`), whatever its
type. `genEvalImpl` (slang-ir-sccp.cpp:905-928) applies the C++ operator to the two doubles and
passes the double result to `IRBuilder::getFloatValue` (slang-ir.cpp:2567-2598), which narrows
it to the literal's type:

* `float`: `FloatBitsToDouble(DoubleToFloatBits(v))`, one round-to-nearest to binary32.
* `half`: `HalfToFloat(FloatToHalf((float)v))`, a round to binary32 and then to binary16.
* `double`: unchanged.
-/
namespace Slang.Float

/-- `IRBuilder::getFloatValue`: narrow a binary64 value (bits) to the format `f`. -/
def normalize (f : Fmt) (v : Nat) : Nat :=
  if f = half then cvt single half (cvt double single v)
  else if f = single then cvt double single v
  else v

/-- The fold of a binary operation on two literals of format `f`: widen both exactly to
binary64, apply the operation in binary64, narrow with `normalize`. -/
def sccpBin (f : Fmt) (op : Fmt → Nat → Nat → Nat) (a b : Nat) : Nat :=
  normalize f (op double (cvt f double a) (cvt f double b))

/-- The fold of a conversion from an integer to the format `f` (slang-ir-sccp.cpp:522-527):
`(double)intVal`, then `normalize`. -/
def sccpOfInt (f : Fmt) (n : Int) : Nat := normalize f (ofInt double n)

/-- The fold of a conversion from a float to `bool` (slang-ir-sccp.cpp:535-537): `floatVal != 0`. -/
def sccpToBool (f : Fmt) (a : Nat) : Bool := ne double (cvt f double a) (zero double false)

/-- The double whose bits are the two's-complement int64 bits of `n`: what `c->value.floatVal`
reads when `c` is an `IRIntLit` (the union `IRConstant::value`). -/
def intLitAsDouble (n : Int) : Nat := (n % 2 ^ 64).toNat

/-- The fold of a comparison whose left operand is a float literal of format `f` and whose right
operand is an integer literal (slang-ir-sccp.cpp:937-981): the float path is taken because one
operand is floating-point, and it reads `floatVal` of both constants. -/
def sccpMixedCmp (f : Fmt) (cmp : Fmt → Nat → Nat → Bool) (a : Nat) (n : Int) : Bool :=
  cmp double (cvt f double a) (intLitAsDouble n)

/-- What the same comparison gives when it is not folded: the integer operand is converted to
the float type, as the emitted HLSL `a == 1` and C++ `a == 1` do. -/
def runtimeMixedCmp (f : Fmt) (cmp : Fmt → Nat → Nat → Bool) (a : Nat) (n : Int) : Bool :=
  cmp f a (ofInt f n)

end Slang.Float

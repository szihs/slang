/-
A software model of IEEE 754 binary floating point on bit patterns, parametric in the format
(binary16, binary32, binary64). Every operation computes the exact result with integers and
rounds it once to nearest, ties to even. No Lean `Float` is used, so every definition here is
open to proofs and to `decide`.

A value is a natural number holding the bit pattern (`bits < 2 ^ f.width`). A finite value with
sign `s`, significand `mant` and exponent `expo` is `(-1)^s * mant * 2^expo`; zeros are finite
with `mant = 0`.

NaN results are the canonical quiet NaN (`qNaN`). IEEE 754 leaves the payload of a NaN result
open, so results are compared with `eqv`, which treats any two NaNs as equal.
-/
namespace Slang.Float

/-- A binary interchange format: `e` exponent bits, `m` fraction bits (precision `m + 1`). -/
structure Fmt where
  e : Nat
  m : Nat
deriving Repr, DecidableEq

def half : Fmt := ⟨5, 10⟩
def single : Fmt := ⟨8, 23⟩
def double : Fmt := ⟨11, 52⟩

namespace Fmt
def width (f : Fmt) : Nat := f.e + f.m + 1
def bias (f : Fmt) : Nat := 2 ^ (f.e - 1) - 1
/-- The all-ones exponent field of infinities and NaNs. -/
def maxE (f : Fmt) : Nat := 2 ^ f.e - 1
/-- The exponent of the unit in the last place of a subnormal: `1 - bias - m`. -/
def qmin (f : Fmt) : Int := 1 - (f.bias : Int) - f.m
/-- The formats the theorems cover: at least two exponent bits and one fraction bit. -/
def WF (f : Fmt) : Prop := 2 ≤ f.e ∧ 1 ≤ f.m
end Fmt

variable (f : Fmt)

/-- The sign bit. -/
def sgn (x : Nat) : Bool := x / 2 ^ (f.e + f.m) % 2 == 1
/-- The biased exponent field. -/
def bexp (x : Nat) : Nat := x / 2 ^ f.m % 2 ^ f.e
/-- The fraction field. -/
def frac (x : Nat) : Nat := x % 2 ^ f.m

/-- The bit pattern with the given fields. -/
def pack (s : Bool) (be fr : Nat) : Nat := (if s then 2 ^ (f.e + f.m) else 0) + be * 2 ^ f.m + fr

def isNaN (x : Nat) : Bool := bexp f x == f.maxE && frac f x != 0
def isInf (x : Nat) : Bool := bexp f x == f.maxE && frac f x == 0
def isZero (x : Nat) : Bool := bexp f x == 0 && frac f x == 0
def isFinite (x : Nat) : Bool := bexp f x != f.maxE

/-- The significand of a finite value: the fraction, plus the hidden bit when normal. -/
def mant (x : Nat) : Nat := if bexp f x = 0 then frac f x else frac f x + 2 ^ f.m
/-- The exponent of the last significand bit of a finite value. -/
def expo (x : Nat) : Int := if bexp f x = 0 then f.qmin else (bexp f x : Int) - f.bias - f.m

def zero (s : Bool) : Nat := pack f s 0 0
def inf (s : Bool) : Nat := pack f s f.maxE 0
/-- The canonical quiet NaN: positive, quiet bit set, rest of the payload zero. -/
def qNaN : Nat := pack f false f.maxE (2 ^ (f.m - 1))
def one : Nat := pack f false f.bias 0
/-- The largest finite value. -/
def maxFinite (s : Bool) : Nat := pack f s (f.maxE - 1) (2 ^ f.m - 1)
/-- The smallest positive subnormal. -/
def minSub (s : Bool) : Nat := pack f s 0 1

/-- Equal as results: both NaN, or the same bits. -/
def eqv (x y : Nat) : Bool := (isNaN f x && isNaN f y) || x == y

/-- Encode a significand `M' ≤ 2^(m+1)` whose last bit has exponent `q`, overflowing to infinity. -/
def finish (s : Bool) (M' : Nat) (q : Int) : Nat :=
  let M'' := if M' = 2 ^ (f.m + 1) then 2 ^ f.m else M'
  let q' := if M' = 2 ^ (f.m + 1) then q + 1 else q
  if M'' < 2 ^ f.m then pack f s 0 M''
  else
    let be : Int := q' + f.m + f.bias
    if (f.maxE : Int) ≤ be then inf f s else pack f s be.toNat (M'' - 2 ^ f.m)

/-- Round `(-1)^s * M * 2^E` to nearest, ties to even. -/
def round (s : Bool) (M : Nat) (E : Int) : Nat :=
  if M = 0 then zero f s
  else
    let q : Int := max ((Nat.log2 M : Int) + E - f.m) f.qmin
    if q ≤ E then finish f s (M * 2 ^ (E - q).toNat) q
    else
      let d := (q - E).toNat
      let t := M / 2 ^ d
      let r := M % 2 ^ d
      let h := 2 ^ d / 2
      finish f s (if h < r ∨ (r = h ∧ t % 2 = 1) then t + 1 else t) q

/-- The signed integer `±mant * 2^(expo - E)` of a finite value, aligned to exponent `E`. -/
def aligned (x : Nat) (E : Int) : Int :=
  (if sgn f x then -1 else 1) * ((mant f x * 2 ^ (expo f x - E).toNat : Nat) : Int)

/-- Negation flips the sign bit, NaNs included. -/
def neg (x : Nat) : Nat := if sgn f x then x - 2 ^ (f.e + f.m) else x + 2 ^ (f.e + f.m)

def abs (x : Nat) : Nat := if sgn f x then x - 2 ^ (f.e + f.m) else x

def add (x y : Nat) : Nat :=
  if isNaN f x || isNaN f y then qNaN f
  else if isInf f x then (if isInf f y && sgn f x != sgn f y then qNaN f else x)
  else if isInf f y then y
  else
    let E := min (expo f x) (expo f y)
    let S := aligned f x E + aligned f y E
    -- An exact zero sum is +0 under round-to-nearest, unless both operands are -0.
    if S = 0 then zero f (sgn f x && sgn f y)
    else round f (decide (S < 0)) S.natAbs E

def sub (x y : Nat) : Nat := add f x (neg f y)

def mul (x y : Nat) : Nat :=
  let s := sgn f x != sgn f y
  if isNaN f x || isNaN f y then qNaN f
  else if isInf f x || isInf f y then (if isZero f x || isZero f y then qNaN f else inf f s)
  else round f s (mant f x * mant f y) (expo f x + expo f y)

/-- Extra quotient bits: enough that the sticky bit sits at least two places below the
rounding position, whatever the operands. -/
def divExtra : Nat := 2 * f.m + 4

def div (x y : Nat) : Nat :=
  let s := sgn f x != sgn f y
  if isNaN f x || isNaN f y then qNaN f
  else if isInf f x then (if isInf f y then qNaN f else inf f s)
  else if isInf f y then zero f s
  else if isZero f y then (if isZero f x then qNaN f else inf f s)
  else
    let K := divExtra f
    let num := mant f x * 2 ^ K
    let qt := num / mant f y
    let r := num % mant f y
    -- The low bit is a sticky bit: set when the quotient is inexact.
    round f s (2 * qt + (if r = 0 then 0 else 1)) (expo f x - expo f y - K - 1)

/-- C `fmod`, SPIR-V `OpFRem`, HLSL `%`: `x - trunc(x / y) * y`, exact, with the sign of `x`. -/
def fmod (x y : Nat) : Nat :=
  if isNaN f x || isNaN f y || isInf f x || isZero f y then qNaN f
  else if isInf f y then x
  else
    let E := min (expo f x) (expo f y)
    let a := mant f x * 2 ^ (expo f x - E).toNat
    let b := mant f y * 2 ^ (expo f y - E).toNat
    round f (sgn f x) (a % b) E

/-- A key that orders non-NaN values: `-0` and `+0` share key 0. -/
def key (x : Nat) : Int :=
  let mag : Int := (x % 2 ^ (f.e + f.m) : Nat)
  if sgn f x then -mag else mag

/-- Ordered comparisons: false when either operand is NaN. `ne` is the unordered negation of
`eq`, true when either operand is NaN, as in C, HLSL and SPIR-V `OpFUnordNotEqual`. -/
def eq (x y : Nat) : Bool := !(isNaN f x || isNaN f y) && key f x == key f y
def lt (x y : Nat) : Bool := !(isNaN f x || isNaN f y) && decide (key f x < key f y)
def le (x y : Nat) : Bool := !(isNaN f x || isNaN f y) && decide (key f x ≤ key f y)
def ne (x y : Nat) : Bool := !eq f x y
def gt (x y : Nat) : Bool := lt f y x
def ge (x y : Nat) : Bool := le f y x

/-- IEEE 754-2019 `minimumNumber`: a NaN operand is ignored, and `-0 < +0`. -/
def minNum (x y : Nat) : Nat :=
  if isNaN f x then (if isNaN f y then qNaN f else y)
  else if isNaN f y then x
  else if key f x < key f y then x
  else if key f y < key f x then y
  else if sgn f x then x else y

/-- IEEE 754-2019 `maximumNumber`. -/
def maxNum (x y : Nat) : Nat :=
  if isNaN f x then (if isNaN f y then qNaN f else y)
  else if isNaN f y then x
  else if key f x < key f y then y
  else if key f y < key f x then x
  else if sgn f x then y else x

/-- Conversion between formats. A NaN becomes the target's quiet NaN, keeping its sign. -/
def cvt (g : Fmt) (x : Nat) : Nat :=
  if isNaN f x then (if sgn f x then neg g (qNaN g) else qNaN g)
  else if isInf f x then inf g (sgn f x)
  else round g (sgn f x) (mant f x) (expo f x)

/-- Conversion of an integer. -/
def ofInt (n : Int) : Nat := if n = 0 then zero f false else round f (decide (n < 0)) n.natAbs 0

/-- The truncation toward zero of a finite value, as an integer. -/
def truncInt (x : Nat) : Int :=
  let e := expo f x
  let mag : Nat := if 0 ≤ e then mant f x * 2 ^ e.toNat else mant f x / 2 ^ (-e).toNat
  if sgn f x then -(mag : Int) else mag

/-- Conversion to an integer type with range `[lo, hi]`: `none` where the result is
target-defined (NaN, infinity, or a truncation out of range). -/
def toInt (lo hi : Int) (x : Nat) : Option Int :=
  if isNaN f x || isInf f x then none
  else
    let t := truncInt f x
    if lo ≤ t ∧ t ≤ hi then some t else none

end Slang.Float

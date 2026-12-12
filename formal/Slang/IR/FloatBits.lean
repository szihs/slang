/-
Exact helpers on IEEE-754 binary64 values, for execution only (no theorem depends on floats):
decomposition into `m * 2^e`, round-to-nearest-even conversion to binary16, and the exact
remainder `fmod`.

binary16 arithmetic is done in binary64 and rounded once to binary16; for `+ - * /` that gives
the correctly rounded binary16 result because 53 ≥ 2·11 + 2 (double rounding is innocuous).
-/
namespace Slang.IR.FloatBits

/-- `|x| = m * 2^e` from the bits of `x`, and the sign bit. Meaningless for NaN and infinity. -/
def decompose (x : Float) : Bool × Nat × Int :=
  let bits := x.toBits.toNat
  let neg := bits / 2^63 % 2 == 1
  let ex : Nat := (bits / 2^52) % 2^11
  let frac := bits % 2^52
  if ex == 0 then (neg, frac, (-1074 : Int))
  else (neg, frac + 2^52, (ex : Int) - 1075)

/-- Round `m * 2^sh` to an integer, ties to even. -/
def roundShift (m : Nat) (sh : Int) : Nat :=
  if sh ≥ 0 then m * 2 ^ sh.toNat
  else
    let d := 2 ^ sh.natAbs
    let q := m / d
    let r := m % d
    if 2 * r > d then q + 1 else if 2 * r < d then q else if q % 2 == 0 then q else q + 1

/-- Round a double to binary16 bits, ties to even. NaN becomes the quiet NaN `0x7E00`. -/
def halfOfDouble (x : Float) : BitVec 16 :=
  let (neg, m, e) := decompose x
  let sign : Nat := if neg then 0x8000 else 0
  if x.isNaN then BitVec.ofNat 16 (sign + 0x7E00)
  else if x.isInf then BitVec.ofNat 16 (sign + 0x7C00)
  else if m == 0 then BitVec.ofNat 16 sign
  else
    let E : Int := (Nat.log2 m : Int) + e
    if E ≥ -14 then
      let q := roundShift m (e - (E - 10))
      let (q, E) := if q == 2^11 then (2^10, E + 1) else (q, E)
      if E > 15 then BitVec.ofNat 16 (sign + 0x7C00)
      else BitVec.ofNat 16 (sign + (E + 15).toNat * 1024 + (q - 1024))
    else
      -- subnormal: units of 2^-24; q = 1024 is the smallest normal, which the encoding
      -- `q` already represents (exponent field 1, fraction 0)
      let q := roundShift m (e + 24)
      BitVec.ofNat 16 (sign + q)

/-- The exact double value of binary16 bits. -/
def doubleOfHalf (b : BitVec 16) : Float :=
  let n := b.toNat
  let neg := n / 0x8000 == 1
  let ef := (n / 1024) % 32
  let f := n % 1024
  let mag : Float :=
    if ef == 31 then (if f == 0 then 1.0 / 0.0 else 0.0 / 0.0)
    else if ef == 0 then Float.scaleB (Float.ofNat f) (-24)
    else Float.scaleB (Float.ofNat (f + 1024)) ((ef : Int) - 25)
  if neg then -mag else mag

/-- C `fmod`: the exact remainder `x - trunc(x / y) * y`, with the sign of `x`. -/
def fmod (x y : Float) : Float :=
  if x.isNaN || y.isNaN || x.isInf || y == 0 then 0.0 / 0.0
  else if y.isInf || x == 0 then x
  else
    let (nx, mx, ex) := decompose x
    let (_, my, ey) := decompose y
    let emin := min ex ey
    let X := mx * 2 ^ (ex - emin).toNat
    let Y := my * 2 ^ (ey - emin).toNat
    let R := X % Y
    let mag := Float.scaleB (Float.ofNat R) emin
    if nx then -mag else mag

end Slang.IR.FloatBits

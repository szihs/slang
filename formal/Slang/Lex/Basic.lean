/-
Shared vocabulary for the lexical-structure models: literal types, results,
small character-class helpers, and exact binary rounding of a positive rational
to an IEEE-754 interchange format (half, float, double).

The rounding function is the reference for both the spec model
(expressions-literal.md:253-260, rules 1-4) and the implementation model
(fast_float is correctly rounded; `_truncateDouble` in
source/compiler-core/slang-lexer.cpp:861-949 rounds or truncates to a narrower
format). It works on exact rationals, so it has no double-rounding of its own.
-/
namespace Slang.Lex

/-- The types a literal can be given. `intptr`/`uintptr` assume 64-bit pointers. -/
inductive Ty where
  | int | uint | int64 | uint64 | intptr | uintptr | half | float | double
  deriving DecidableEq, Repr, Inhabited

def Ty.name : Ty → String
  | .int => "int" | .uint => "uint" | .int64 => "int64_t" | .uint64 => "uint64_t"
  | .intptr => "intptr_t" | .uintptr => "uintptr_t" | .half => "half"
  | .float => "float" | .double => "double"

/-- Radix of an integer literal body. -/
inductive Base where
  | dec | hex | bin | oct
  deriving DecidableEq, Repr, Inhabited

def Base.radix : Base → Nat
  | .dec => 10 | .hex => 16 | .bin => 2 | .oct => 8

/-- Width part of an integer suffix (expressions-literal.md:48). -/
inductive Width where
  | none | l | ll | z
  deriving DecidableEq, Repr, Inhabited

structure IntSuffix where
  unsigned : Bool
  width : Width
  deriving DecidableEq, Repr, Inhabited

def isDec (c : Char) : Bool := '0' ≤ c && c ≤ '9'
def isHex (c : Char) : Bool := isDec c || ('a' ≤ c && c ≤ 'f') || ('A' ≤ c && c ≤ 'F')
def isAlnumU (c : Char) : Bool :=
  ('a' ≤ c && c ≤ 'z') || ('A' ≤ c && c ≤ 'Z') || isDec c || c == '_'

def hexVal (c : Char) : Nat :=
  if isDec c then c.toNat - '0'.toNat
  else if 'a' ≤ c && c ≤ 'f' then c.toNat - 'a'.toNat + 10
  else if 'A' ≤ c && c ≤ 'F' then c.toNat - 'A'.toNat + 10
  else 0

/-- Value of a digit list in a radix (most significant first). -/
def digitsVal (r : Nat) (ds : List Char) : Nat :=
  ds.foldl (fun acc c => acc * r + hexVal c) 0

/-- An IEEE-754 binary interchange format: `p` significand bits including the
hidden bit, `ebits` exponent bits. -/
structure Fmt where
  p : Nat
  ebits : Nat
  deriving DecidableEq, Repr

def Fmt.half : Fmt := ⟨11, 5⟩
def Fmt.single : Fmt := ⟨24, 8⟩
def Fmt.double : Fmt := ⟨53, 11⟩

def Fmt.bias (f : Fmt) : Nat := 2 ^ (f.ebits - 1) - 1
/-- Smallest normal exponent, `1 - bias`. -/
def Fmt.emin (f : Fmt) : Int := 1 - (f.bias : Int)
/-- Largest finite exponent, `bias`. -/
def Fmt.emax (f : Fmt) : Int := f.bias

def Fmt.infBits (f : Fmt) : Nat := (2 ^ f.ebits - 1) * 2 ^ (f.p - 1)

inductive Rnd where
  | nearestEven | towardZero
  deriving DecidableEq, Repr

/-- `2^e` as a rational numerator/denominator pair, for integer `e`. -/
def pow2 (e : Int) : Nat × Nat :=
  if e ≥ 0 then (2 ^ e.toNat, 1) else (1, 2 ^ (-e).toNat)

/-- floor(log2 (n/d)) for n, d > 0. -/
def flog2 (n d : Nat) : Int :=
  -- start from the bit-length estimate and correct by at most one step each way
  let e0 : Int := (Nat.log2 n : Int) - (Nat.log2 d : Int)
  let (a, b) := pow2 e0
  -- 2^e0 ≤ n/d  ⇔  a*d ≤ n*b
  if a * d ≤ n * b then
    let (a', b') := pow2 (e0 + 1)
    if a' * d ≤ n * b' then e0 + 1 else e0
  else e0 - 1

/-- Round the positive rational `n/d` to format `f`, returning the bit pattern of
the result (positive sign). `n = 0` gives `0`. -/
def roundBits (f : Fmt) (m : Rnd) (n d : Nat) : Nat :=
  if n = 0 ∨ d = 0 then 0 else
  let e := flog2 n d
  let eq : Int := (max e f.emin) - ((f.p : Int) - 1)    -- quantum exponent
  -- scaled = n/d / 2^eq = num/den
  let (a, b) := pow2 eq
  let num := n * b
  let den := d * a
  let q := num / den
  let r := num % den
  let up := match m with
    | .towardZero => false
    | .nearestEven => 2 * r > den || (2 * r == den && q % 2 == 1)
  let q := if up then q + 1 else q
  -- renormalise if rounding carried into a new binade
  let (q, eq) := if q = 2 ^ f.p then (2 ^ (f.p - 1), eq + 1) else (q, eq)
  if eq + ((f.p : Int) - 1) > f.emax then f.infBits
  else if q < 2 ^ (f.p - 1) then q                           -- subnormal or zero
  else
    let be := (eq + ((f.p : Int) - 1) + (f.bias : Int)).toNat
    be * 2 ^ (f.p - 1) + (q - 2 ^ (f.p - 1))

/-- Decode bits of a format back to an exact rational `(num, den)`; `none` for inf/NaN. -/
def decodeBits (f : Fmt) (bits : Nat) : Option (Nat × Nat) :=
  let frac := bits % 2 ^ (f.p - 1)
  let be := (bits / 2 ^ (f.p - 1)) % 2 ^ f.ebits
  if be = 2 ^ f.ebits - 1 then none
  else if be = 0 then
    let (a, b) := pow2 (f.emin - ((f.p : Int) - 1))
    some (frac * a, b)
  else
    let (a, b) := pow2 ((be : Int) - f.bias - ((f.p : Int) - 1))
    some ((frac + 2 ^ (f.p - 1)) * a, b)

def Ty.fmt? : Ty → Option Fmt
  | .half => some .half | .float => some .single | .double => some .double | _ => none

/-- Integer types: bit width and signedness. -/
def Ty.intInfo? : Ty → Option (Nat × Bool)
  | .int => some (32, true) | .uint => some (32, false)
  | .int64 => some (64, true) | .uint64 => some (64, false)
  | .intptr => some (64, true) | .uintptr => some (64, false)
  | _ => none

/-- Wrap a mathematical integer into a type and then to its 64-bit pattern. -/
def wrap64 (t : Ty) (x : Int) : Nat :=
  match t.intInfo? with
  | some (w, signed) =>
    let m := (x % (2 ^ w : Int)).toNat
    if signed && m ≥ 2 ^ (w - 1) then (2 ^ 64 - 2 ^ w + m) else m
  | none => 0

end Slang.Lex

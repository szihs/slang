/-
The specification's rules for numeric and character literals, transcribed from
the spec checkout (spec-clone/repo/specification/):

* expressions-literal.md:13-48   integer literal grammar
* expressions-literal.md:50-125  integer literal typing table and unary-minus exceptions
* expressions-literal.md:177-260 floating-point grammar and evaluation rules
* expressions-literal.md:430-452 character literals
* lexical-structure.md:80-104    an older, conflicting statement of integer literals
                                 (modelled separately as `LexStructSpec`)

Every recogniser here is a total function on `List Char`, so agreement questions
over a bounded set of spellings are decidable.
-/
import Slang.Lex.Basic

namespace Slang.Lex
namespace Spec

/-! ## Integer literals (expressions-literal.md) -/

/-- `IntegerSuffix` (expressions-literal.md:42-48): `U W?` or `W U?`,
with `U ∈ {u,U}` and `W ∈ {l,L,ll,LL,z,Z}`. -/
def widthOf : List Char → Option (Width × List Char)
  | 'l' :: 'l' :: r => some (.ll, r)
  | 'L' :: 'L' :: r => some (.ll, r)
  | 'l' :: r => some (.l, r)
  | 'L' :: r => some (.l, r)
  | 'z' :: r => some (.z, r)
  | 'Z' :: r => some (.z, r)
  | _ => none

def isU (c : Char) : Bool := c == 'u' || c == 'U'

def suffix : List Char → Option IntSuffix
  | [] => some ⟨false, .none⟩
  | [c] => if isU c then some ⟨true, .none⟩ else
      match widthOf [c] with
      | some (w, []) => some ⟨false, w⟩
      | _ => none
  | c :: r =>
      if isU c then
        match widthOf r with
        | some (w, []) => some ⟨true, w⟩
        | _ => none
      else
        match widthOf (c :: r) with
        | some (w, []) => some ⟨false, w⟩
        | some (w, [u]) => if isU u then some ⟨true, w⟩ else none
        | _ => none

/-- Split off the body (expressions-literal.md:15-40). Digits are taken greedily;
the grammar's suffix alphabet is disjoint from each digit alphabet, so greedy
splitting finds the only parse. -/
def intBody : List Char → Option (Base × List Char × List Char)
  | '0' :: x :: r =>
      if x == 'x' || x == 'X' then
        let ds := r.takeWhile isHex
        if ds.isEmpty then none else some (.hex, ds, r.drop ds.length)
      else if x == 'b' || x == 'B' then
        let ds := r.takeWhile (fun c => c == '0' || c == '1')
        if ds.isEmpty then none else some (.bin, ds, r.drop ds.length)
      else if '0' ≤ x && x ≤ '7' then
        let ds := (x :: r).takeWhile (fun c => '0' ≤ c && c ≤ '7')
        some (.oct, ds, (x :: r).drop ds.length)
      else some (.dec, ['0'], x :: r)
  | ['0'] => some (.dec, ['0'], [])
  | c :: r =>
      if '1' ≤ c && c ≤ '9' then
        let ds := (c :: r).takeWhile isDec
        some (.dec, ds, (c :: r).drop ds.length)
      else none
  | [] => none

/-- A spelling is an integer literal per the grammar. -/
def intLit (s : List Char) : Option (Base × Nat × IntSuffix) :=
  match intBody s with
  | some (b, ds, rest) =>
      match suffix rest with
      | some sfx => some (b, digitsVal b.radix ds, sfx)
      | none => none
  | none => none

/-- The typing table (expressions-literal.md:94-119), 64-bit pointers. Returns
the type and whether the row is marked (*) "warning"; `none` is the overflow
error (expressions-literal.md:134). -/
def intType (b : Base) (v : Nat) (s : IntSuffix) : Option (Ty × Bool) :=
  let dec := b == .dec
  match s.unsigned, s.width with
  | false, .none | false, .l =>
      if dec then
        if v ≤ 2147483647 then some (.int, false)
        else if v ≤ 9223372036854775807 then some (.int64, false)
        else if v ≤ 18446744073709551615 then some (.uint64, true)
        else none
      else
        if v ≤ 0x7FFFFFFF then some (.int, false)
        else if v ≤ 0xFFFFFFFF then some (.uint, false)
        else if v ≤ 0x7FFFFFFFFFFFFFFF then some (.int64, false)
        else if v ≤ 0xFFFFFFFFFFFFFFFF then some (.uint64, false)
        else none
  | false, .ll =>
      if dec then
        if v ≤ 9223372036854775807 then some (.int64, false)
        else if v ≤ 18446744073709551615 then some (.uint64, true)
        else none
      else
        if v ≤ 0x7FFFFFFFFFFFFFFF then some (.int64, false)
        else if v ≤ 0xFFFFFFFFFFFFFFFF then some (.uint64, false)
        else none
  | true, .none | true, .l =>
      if v ≤ 4294967295 then some (.uint, false)
      else if v ≤ 18446744073709551615 then some (.uint64, false)
      else none
  | true, .ll =>
      if v ≤ 18446744073709551615 then some (.uint64, false) else none
  | false, .z =>
      if dec then
        if v ≤ 9223372036854775807 then some (.intptr, false)
        else if v ≤ 18446744073709551615 then some (.uintptr, true)
        else none
      else if v ≤ 0xFFFFFFFFFFFFFFFF then some (.intptr, false) else none
  | true, .z =>
      if v ≤ 18446744073709551615 then some (.uintptr, false) else none

/-- Unary-minus exceptions (expressions-literal.md:82-90), 64-bit pointers:
the literal's type when it is the operand of unary minus, if an exception applies. -/
def minusException (b : Base) (v : Nat) (s : IntSuffix) : Option Ty :=
  if b != .dec || s.unsigned then none else
  match s.width with
  | .none | .l => if v = 2147483648 then some .int
                  else if v = 9223372036854775808 then some .int64 else none
  | .ll => if v = 9223372036854775808 then some .int64 else none
  | .z => if v = 9223372036854775808 then some .intptr else none

/-! ## Floating-point literals (expressions-literal.md:177-260) -/

/-- `DecExponentNumeric` / `HexExponentNumeric` after the marker: `[+-]? D+`.
Returns the signed exponent and the rest. -/
def expDigits (s : List Char) : Option (Int × List Char) :=
  let (neg, r) := match s with
    | '+' :: r => (false, r)
    | '-' :: r => (true, r)
    | r => (false, r)
  let ds := r.takeWhile isDec
  if ds.isEmpty then none else
  let v : Int := digitsVal 10 ds
  some (if neg then -v else v, r.drop ds.length)

/-- An exponent: either a numeric exponent with the given markers, or `#INF`. -/
inductive Exp where
  | num (e : Int)
  | inf
  deriving DecidableEq, Repr

def exponent (markers : List Char) : List Char → Option (Exp × List Char)
  | '#' :: 'I' :: 'N' :: 'F' :: r => some (.inf, r)
  | c :: r => if markers.contains c then (expDigits r).map (fun (e, r') => (.num e, r')) else none
  | [] => none

/-- `FloatSuffix` (expressions-literal.md:216-222); empty means `float` (line 229). -/
def floatSuffix : List Char → Option Ty
  | [] => some .float
  | ['f'] | ['F'] => some .float
  | ['h'] | ['H'] | ['h', 'f'] | ['H', 'F'] | ['f', 'h'] | ['F', 'H'] => some .half
  | ['l'] | ['L'] | ['l', 'f'] | ['L', 'F'] | ['f', 'l'] | ['F', 'L'] => some .double
  | _ => none

/-- A parsed float literal: radix (10 or 16), significand digits before and after
the separator, the exponent, and the type. -/
structure FloatLit where
  hex : Bool
  intDigits : List Char
  fracDigits : List Char
  exp : Exp
  ty : Ty
  deriving Repr

/-- Decimal body forms 1-3 (expressions-literal.md:183-192). -/
def decFloat (s : List Char) : Option FloatLit :=
  let a := s.takeWhile isDec
  let r := s.drop a.length
  match r with
  | '.' :: r2 =>
      let b := r2.takeWhile isDec
      let r3 := r2.drop b.length
      if a.isEmpty && b.isEmpty then none else
      -- form 2 (a nonempty, b may be empty) or form 3 (b nonempty); exponent optional
      let (e, r4) := match exponent ['e', 'E'] r3 with
        | some (e, r4) => (e, r4)
        | none => (.num 0, r3)
      (floatSuffix r4).map fun t => ⟨false, a, b, e, t⟩
  | _ =>
      -- form 1: digits and a mandatory exponent
      if a.isEmpty then none else
      match exponent ['e', 'E'] r with
      | some (e, r4) => (floatSuffix r4).map fun t => ⟨false, a, [], e, t⟩
      | none => none

/-- Hex body forms 1-3 (expressions-literal.md:200-214): the exponent is mandatory. -/
def hexFloat : List Char → Option FloatLit
  | '0' :: x :: s =>
      if !(x == 'x' || x == 'X') then none else
      let a := s.takeWhile isHex
      let r := s.drop a.length
      let (b, r3, dot) := match r with
        | '.' :: r2 => (r2.takeWhile isHex, r2.drop (r2.takeWhile isHex).length, true)
        | _ => ([], r, false)
      if a.isEmpty && b.isEmpty then none else
      if !dot && a.isEmpty then none else
      match exponent ['p', 'P'] r3 with
      | some (e, r4) => (floatSuffix r4).map fun t => ⟨true, a, b, e, t⟩
      | none => none
  | _ => none

def floatLit (s : List Char) : Option FloatLit :=
  match hexFloat s with
  | some f => some f
  | none => decFloat s

/-- Exact value `num/den` of a finite float literal. Exponents are clamped to a
range far outside every format, which does not change the rounded result. -/
def FloatLit.exact (f : FloatLit) (e : Int) : Nat × Nat :=
  let ds := f.intDigits ++ f.fracDigits
  if f.hex then
    let m := digitsVal 16 ds
    let e' := max (-5000) (min 5000 (e - 4 * (f.fracDigits.length : Int)))
    let (a, b) := pow2 e'
    (m * a, b)
  else
    let m := digitsVal 10 ds
    let e' := max (-(1200 + (ds.length : Int))) (min 1200 (e - (f.fracDigits.length : Int)))
    if e' ≥ 0 then (m * 10 ^ e'.toNat, 1) else (m, 10 ^ (-e').toNat)

/-- Value bits and warning flag by rules 1-4 (expressions-literal.md:253-260):
decimal rounds to nearest-even silently; hexadecimal truncates toward zero and
warns when that changes the value; overflow gives infinity with a warning;
a non-zero value that becomes zero warns. -/
def floatValue (f : FloatLit) : Option (Nat × Bool) := do
  let fmt ← f.ty.fmt?
  match f.exp with
  | .inf => pure (fmt.infBits, false)
  | .num e =>
    let (n, d) := f.exact e
    let mode := if f.hex then Rnd.towardZero else Rnd.nearestEven
    let bits := roundBits fmt mode n d
    let isInf : Bool := bits == fmt.infBits
    let flushed : Bool := n != 0 && bits == 0
    let truncated : Bool := f.hex && (match decodeBits fmt bits with
      | some (a, b) => a * d != n * b
      | none => false)
    pure (bits, isInf || flushed || truncated)

/-! ## Character literals (expressions-literal.md:430-452) -/

/-- One escape after the backslash (expressions-literal.md:312-323, table 365-383).
Returns the value and the rest. Octal escapes are limited to 0-255 in character
literals (line 452); hex escapes to `uint` (line 451). -/
def escape : List Char → Option (Nat × List Char)
  | c :: r =>
    match c with
    | '\'' => some (39, r) | '"' => some (34, r) | '\\' => some (92, r) | '?' => some (63, r)
    | 'a' => some (7, r) | 'b' => some (8, r) | 'f' => some (12, r) | 'n' => some (10, r)
    | 'r' => some (13, r) | 't' => some (9, r) | 'v' => some (11, r)
    | 'x' =>
        match r with
        | '{' :: r2 =>
            let ds := r2.takeWhile isHex
            match r2.drop ds.length with
            | '}' :: r3 => if ds.isEmpty then none else
                let v := digitsVal 16 ds
                if v < 2 ^ 32 then some (v, r3) else none
            | _ => none
        | _ =>
            let ds := r.takeWhile isHex
            if ds.isEmpty then none else
            let v := digitsVal 16 ds
            if v < 2 ^ 32 then some (v, r.drop ds.length) else none
    | 'u' =>
        match r with
        | '{' :: r2 =>
            let ds := r2.takeWhile isHex
            match r2.drop ds.length with
            | '}' :: r3 => if ds.isEmpty then none else
                let v := digitsVal 16 ds
                if v < 2 ^ 32 then some (v, r3) else none
            | _ => none
        | _ =>
            let ds := (r.take 4)
            if ds.length == 4 && ds.all isHex then some (digitsVal 16 ds, r.drop 4) else none
    | 'U' =>
        let ds := (r.take 8)
        if ds.length == 8 && ds.all isHex then some (digitsVal 16 ds, r.drop 8) else none
    | _ =>
        if '0' ≤ c && c ≤ '7' then
          let ds := (c :: r).takeWhile (fun c => '0' ≤ c && c ≤ '7') |>.take 3
          let v := digitsVal 8 ds
          if v ≤ 255 then some (v, (c :: r).drop ds.length) else none
        else none
  | [] => none

/-- `CharLiteral` (expressions-literal.md:432-441) with type `uint` (line 446).
The argument is the spelling including both quotes. -/
def charLit (s : List Char) : Option Nat :=
  match s with
  | '\'' :: r =>
      match r.reverse with
      | '\'' :: body =>
          match body.reverse with
          | ['\\'] => none
          | '\\' :: e => match escape e with
                         | some (v, []) => some v
                         | _ => none
          | [c] => if c == '\'' || c == '\n' || c == '\r' then none else some c.toNat
          | _ => none
      | _ => none
  | _ => none

end Spec

/-! ## The older statement in lexical-structure.md:80-104 -/
namespace LexStructSpec

/-- lexical-structure.md:82-98: optional `0x`/`0X`/`0b`/`0B`, then digits that may
include `_` (ignored, line 98); a `0` prefix does not mean octal (lines 91-92). -/
def intBody (s : List Char) : Option (Nat × Nat × List Char) :=
  let (radix, r) := match s with
    | '0' :: 'x' :: r | '0' :: 'X' :: r => (16, r)
    | '0' :: 'b' :: r | '0' :: 'B' :: r => (2, r)
    | r => (10, r)
  let ok (c : Char) : Bool := c == '_' || (if radix == 16 then isHex c else isDec c)
  let ds := r.takeWhile ok
  let digits := ds.filter (· ≠ '_')
  if digits.isEmpty then none
  else if digits.any (fun c => hexVal c ≥ radix) then none   -- line 97
  else some (radix, digitsVal radix digits, r.drop ds.length)

/-- lexical-structure.md:100-104: `u` → uint, `l`/`ll` → int64_t,
`ul`/`ull` → uint64_t. No rule is given for an unsuffixed literal. -/
def suffixType : List Char → Option (Option Ty)
  | [] => some none
  | ['u'] => some (some .uint)
  | ['l'] | ['l', 'l'] => some (some .int64)
  | ['u', 'l'] | ['u', 'l', 'l'] => some (some .uint64)
  | _ => none

end LexStructSpec
end Slang.Lex

namespace Slang.Lex.Spec

/-- What the spec says of a spelling, optionally under unary minus: type, value
(integers as 64-bit patterns, floats as the magnitude's bits) and whether a
warning is required. `none` means the spelling is not a valid literal, or it
overflows every type. -/
def outcome (s : List Char) (neg : Bool := false) : Option (Ty × Nat × Bool) :=
  match intLit s with
  | some (b, v, sfx) =>
    match (if neg then minusException b v sfx else none) with
    | some t => some (t, wrap64 t (-(v : Int)), false)
    | none =>
      match intType b v sfx with
      | some (t, w) => some (t, wrap64 t (if neg then -(v : Int) else v), w)
      | none => none
  | none =>
    match floatLit s with
    | some f => (floatValue f).map fun (bits, w) => (f.ty, bits, w)
    | none => none

end Slang.Lex.Spec

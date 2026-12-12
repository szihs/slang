/-
A transcription of what Slang's front end does with a numeric or character
literal spelling, at commit 986e2f3d82:

* source/compiler-core/slang-lexer.cpp
    497-562   `_lexDigits`
    564-586   `_maybeLexNumberSuffix`
    588-649   `_isNumberExponent`, `_maybeLexNumberExponent`
    651-692   `_lexNumberAfterDecimalPoint`, `_lexNumber`
    694-841   `_maybeReadDigit`, `_readOptionalBase`, `getIntegerLiteralValue`
    966-1138  `_hexFloatLiteralToDouble`
    1140-1394 `getFloatingPointLiteralValue`
    1401-1728 `_parseHexNumber`, `_decodeStringEscape`, `getCharLiteralValue`
    2013-2127 the `.`/digit arms of `_lexTokenImpl`
* source/slang/parser/slang-parser.cpp
    9334-9479 `_determineIntegerLiteralType` (Slang branch; the GLSL branch is not modelled)
    9481-9599 `parseIntegerLiteralExpr` (suffix parsing)
    9601-9687 `parseFloatingPointLiteralExpr`
    10722-10790 the unary-minus fold in `parsePrefixExpr`
* source/slang/semantic-checking/slang-check-expr.cpp:2515-2527 (deferred 40004 warning)

Diagnostic codes are the ones slangc prints: 10002 (octal warning), 10003
(invalid digit, error), 10012 (too large for any type, error), 39999 (invalid
integer suffix / invalid float number / invalid float suffix; all errors),
40004 (signed overflow interpreted as unsigned, warning), 40009/40010/40019
(float unrepresentable / too small / hex precision lost; warnings).
-/
import Slang.Lex.Basic

namespace Slang.Lex
namespace Impl

inductive Kind where
  | intLit | floatLit | notNumber
  deriving DecidableEq, Repr

/-- Lexer state: remaining input and diagnostics so far. -/
structure St where
  rest : List Char
  diags : List Nat
  deriving Repr

def peek (s : St) (k : Nat := 0) : Char := (s.rest.drop k).headD '\x00'
def adv (s : St) : St := { s with rest := s.rest.drop 1 }

/-- `_lexDigits` (slang-lexer.cpp:497-562). A decimal digit at or above the base
is diagnosed (10003) and consumed; letters `a-f` stop the scan when `base ≤ 10`. -/
def lexDigits (base : Nat) : Nat → St → St
  | 0, s => s
  | fuel + 1, s =>
    let c := peek s
    if isDec c then
      let s := if hexVal c ≥ base then { s with diags := s.diags ++ [10003] } else s
      lexDigits base fuel (adv s)
    else if isHex c then
      if base ≤ 10 then s else lexDigits base fuel (adv s)
    else s

/-- `_maybeLexNumberSuffix` (564-586): any run of `[A-Za-z0-9_]`. -/
def lexSuffix (s : St) : St := { s with rest := s.rest.dropWhile isAlnumU }

/-- `_maybeLexNumberExponent` (611-649). The `#INF` branch consumes characters as
long as they match, and reports failure without restoring them. -/
def lexExponent (base : Nat) (s : St) : Bool × St :=
  if peek s == '#' then
    let rec go : List Char → St → Bool × St
      | [], s => (true, s)
      | c :: cs, s => if peek s == c then go cs (adv s) else (false, s)
    go ['#', 'I', 'N', 'F'] s
  else
    let c := peek s
    let isExp := ((c == 'e' || c == 'E') && base == 10) || ((c == 'p' || c == 'P') && base == 16)
    if !isExp then (false, s) else
    let s := adv s
    let s := if peek s == '+' || peek s == '-' then adv s else s
    (true, lexDigits 10 s.rest.length s)

def lexAfterDecimalPoint (base : Nat) (s : St) : Kind × St :=
  let s := lexDigits base s.rest.length s
  let (_, s) := lexExponent base s
  (.floatLit, lexSuffix s)

/-- `_lexNumber` (659-692). -/
def lexNumber (base : Nat) (s : St) : Kind × St :=
  let s := lexDigits base s.rest.length s
  let (k, s) :=
    if peek s == '.' && !(peek s 1 == 'x' || peek s 1 == 'r') then
      (Kind.floatLit, lexDigits base s.rest.length (adv s))
    else (Kind.intLit, s)
  let (e, s) := lexExponent base s
  let k := if e then .floatLit else k
  (k, lexSuffix s)

/-- The number-starting arms of `_lexTokenImpl` (2013-2127). -/
def lexToken (s : St) : Kind × St :=
  let c := peek s
  if c == '.' then
    if isDec (peek s 1) then lexAfterDecimalPoint 10 (adv s) else (.notNumber, s)
  else if '1' ≤ c && c ≤ '9' then lexNumber 10 s
  else if c == '0' then
    let s := adv s
    let d := peek s
    if d == '.' then
      if peek s 1 == 'x' || peek s 1 == 'r' then (.intLit, lexSuffix s)
      else lexAfterDecimalPoint 10 (adv s)
    else if d == 'x' || d == 'X' then lexNumber 16 (adv s)
    else if d == 'b' || d == 'B' then lexNumber 2 (adv s)
    else if isDec d then lexNumber 8 { s with diags := s.diags ++ [10002] }
    else
      let (e, s) := lexExponent 10 s
      if e then (.floatLit, lexSuffix s) else (.intLit, lexSuffix s)
  else (.notNumber, s)

/-! ### Integer value and type -/

/-- `_readOptionalBase` (753-789). -/
def readBase : List Char → Nat × List Char
  | '0' :: 'x' :: r | '0' :: 'X' :: r => (16, r)
  | '0' :: 'b' :: r | '0' :: 'B' :: r => (2, r)
  | '0' :: c :: r => if isDec c then (8, c :: r) else (10, c :: r)
  | '0' :: [] => (10, [])
  | s => (10, s)

/-- `_maybeReadDigit` (694-751) iterated by `getIntegerLiteralValue` (792-841):
`_` is skipped anywhere, decimal digits are read in every base (the base check
is the lexer's), and the value wraps modulo 2^64 with an overflow flag. -/
def readValue (base : Nat) : List Char → Nat → Bool → Nat × Bool × List Char
  | [], v, o => (v, o, [])
  | c :: r, v, o =>
    if c == '_' then readValue base r v o
    else if isDec c || (isHex c && base > 10) then
      let d := hexVal c
      let o := o || decide (v > (2 ^ 64 - 1 - d) / base)
      readValue base r ((v * base + d) % 2 ^ 64) o
    else (v, o, c :: r)

/-- Suffix loop of `parseIntegerLiteralExpr` (9504-9561): returns the parsed
width, unsignedness and whether any character was rejected. -/
def parseSuffix : List Char → Width → Bool → Bool → Width × Bool × Bool
  | [], w, u, bad => (w, u, bad)
  | c :: r, w, u, bad =>
    if c == 'l' || c == 'L' then
      if w != .none then parseSuffix r w u true
      else match r with
        | c' :: r' => if c' == c then parseSuffix r' .ll u bad else parseSuffix (c' :: r') .l u bad
        | [] => parseSuffix [] .l u bad
    else if c == 'u' || c == 'U' then
      if u then parseSuffix r w u true else parseSuffix r w true bad
    else if c == 'z' || c == 'Z' then
      if w != .none then parseSuffix r w u true else parseSuffix r .z u bad
    else parseSuffix r w u true

/-- Result of `_determineIntegerLiteralType` (9334-9479), Slang branch: the type,
whether `signedMinimumIntException` is set, and whether the 40004 warning is
issued immediately. -/
def intType (v : Nat) (dec : Bool) (w : Width) (u : Bool) : Ty × Bool × Bool :=
  let i32 := 2147483647
  let i64 := 9223372036854775807
  let u32 := 4294967295
  if dec then
    let ll : Unit → Ty × Bool × Bool := fun _ =>
      if !u then
        if v ≤ i64 then (.int64, false, false)
        else if v = i64 + 1 then (.uint64, true, false)
        else (.uint64, false, true)
      else (.uint64, false, false)
    match w with
    | .none | .l =>
      if !u then
        if v ≤ i32 then (.int, false, false)
        else if v = i32 + 1 then (.int64, true, false)
        else ll ()
      else if v ≤ u32 then (.uint, false, false) else ll ()
    | .ll => ll ()
    | .z =>
      if !u then
        if v ≤ i64 then (.intptr, false, false)
        else if v = i64 + 1 then (.uintptr, true, false)
        else (.uintptr, false, true)
      else (.uintptr, false, false)
  else
    let ll : Unit → Ty × Bool × Bool := fun _ =>
      if !u && v ≤ i64 then (.int64, false, false) else (.uint64, false, false)
    match w with
    | .none | .l =>
      if !u && v ≤ i32 then (.int, false, false)
      else if v ≤ u32 then (.uint, false, false)
      else ll ()
    | .ll => ll ()
    | .z => (if u then .uintptr else .intptr, false, false)

/-- What the front end makes of one literal, optionally under a unary minus. -/
structure Outcome where
  /-- the spelling lexes as exactly one number token -/
  oneToken : Bool
  kind : Kind
  /-- diagnostic codes, in order; errors and warnings together -/
  diags : List Nat
  ty : Option Ty
  /-- value: integers modulo 2^64 after conversion to 64 bits; floats as bits -/
  bits : Nat
  deriving Repr

def errorCodes : List Nat := [10003, 10012, 39999]
def Outcome.accepted (o : Outcome) : Bool :=
  o.oneToken && o.kind != .notNumber && !(o.diags.any (errorCodes.contains ·))

def intOutcome (s : List Char) (neg : Bool) (lexDiags : List Nat) : Outcome :=
  let (base, r) := readBase s
  let (v, ovf, sfx) := readValue base r 0 false
  let (w, u, bad) := parseSuffix sfx .none false false
  let d1 := lexDiags ++ (if ovf then [10012] else []) ++ (if bad then [39999] else [])
  if ovf then ⟨true, .intLit, d1, some .uint64, wrap64 .uint64 (if neg then -(v : Int) else v)⟩
  else
  let (t, exc, warn) := intType v (base == 10) w u
  if neg && exc then
    -- parsePrefixExpr: demote to the signed type, no diagnostic
    let t' := if v = 2147483648 then Ty.int else if t == .uintptr then .intptr else .int64
    ⟨true, .intLit, d1, some t', wrap64 t' (-(v : Int))⟩
  else
    -- deferred 40004 for the 2^63 literal without minus (slang-check-expr.cpp:2521);
    -- the 2^31 exception has type int64 and is never diagnosed
    let late := exc && (t == .uint64 || t == .uintptr)
    let d := d1 ++ (if warn || late then [40004] else [])
    ⟨true, .intLit, d, some t, wrap64 t (if neg then -(v : Int) else v)⟩

/-! ### Floating-point value -/

def floatSuffixTy : List Char → Option Ty
  | [] | ['f'] | ['F'] => some .float
  | ['h'] | ['H'] | ['h', 'f'] | ['H', 'F'] | ['f', 'h'] | ['F', 'H'] => some .half
  | ['l'] | ['L'] | ['l', 'f'] | ['L', 'F'] | ['f', 'l'] | ['F', 'L'] => some .double
  | _ => none

/-- Accepted prefix of `fast_float::from_chars` (general format) on the decimal
"number" part: `D* (. D*)? ([eE][+-]?D+)?` with at least one mantissa digit.
Returns the exact value pieces and the unconsumed rest. -/
def fastFloat (s : List Char) : Option ((List Char × List Char × Int) × List Char) :=
  let a := s.takeWhile isDec
  let r := s.drop a.length
  let (b, r) := match r with
    | '.' :: r2 => (r2.takeWhile isDec, r2.drop (r2.takeWhile isDec).length)
    | _ => ([], r)
  if a.isEmpty && b.isEmpty then none else
  let tryExp : Option (Int × List Char) := match r with
    | c :: r2 =>
      if c == 'e' || c == 'E' then
        let (neg, r3) := match r2 with
          | '+' :: r3 => (false, r3) | '-' :: r3 => (true, r3) | r3 => (false, r3)
        let ds := r3.takeWhile isDec
        if ds.isEmpty then none else
        let v : Int := digitsVal 10 ds
        some (if neg then -v else v, r3.drop ds.length)
      else none
    | [] => none
  match tryExp with
  | some (e, r') => some ((a, b, e), r')
  | none => some ((a, b, 0), r)

/-- `_hexFloatLiteralToDouble` (966-1138) on the hex "number" part: returns the
significand digits (before/after the dot), exponent, and the position reached.
A lone `.` counts as a parsed significand (line 1028: `cursor != start`). -/
def hexNumber (s : List Char) : (List Char × List Char × Int) × List Char :=
  let a := s.takeWhile isHex
  let r := s.drop a.length
  let (b, r, dotSeen) := match r with
    | '.' :: r2 => (r2.takeWhile isHex, r2.drop (r2.takeWhile isHex).length, true)
    | _ => ([], r, false)
  let consumed := !a.isEmpty || dotSeen
  if !consumed then (([], [], 0), s) else
  match r with
  | c :: r2 =>
    if c == 'p' || c == 'P' then
      let (neg, r3) := match r2 with
        | '+' :: r3 => (false, r3) | '-' :: r3 => (true, r3) | r3 => (false, r3)
      let ds := r3.takeWhile isDec
      if ds.isEmpty then ((a, b, 0), r)        -- `suffix` stays before the `p`
      else
        let v : Int := digitsVal 10 ds
        ((a, b, if neg then -v else v), r3.drop ds.length)
    else ((a, b, 0), r)
  | [] => ((a, b, 0), [])

/-- `getFloatingPointLiteralValue` (1140-1394) plus the diagnostics of
`parseFloatingPointLiteralExpr` (9601-9687). -/
def floatOutcome (s : List Char) (lexDiags : List Nat) : Outcome :=
  let (hex, body) := match s with
    | '0' :: 'x' :: r | '0' :: 'X' :: r => (true, r)
    | r => (false, r)
  -- split into number and (#INF +) suffix
  let (number, rest) :=
    if hex then
      let rec scan : List Char → List Char → List Char × List Char
        | [], acc => (acc.reverse, [])
        | c :: r, acc =>
          if c == '#' then (acc.reverse, c :: r)
          else if c == 'p' || c == 'P' then
            let e := r.takeWhile (fun c => isDec c || c == '+' || c == '-')
            ((c :: acc).reverse ++ e, r.drop e.length)
          else scan r (c :: acc)
      scan body []
    else
      let n := body.takeWhile (fun c => isDec c || c == 'e' || c == 'E' || c == '+' || c == '-' || c == '.')
      (n, body.drop n.length)
  let (isInf, sfx) := match rest with
    | '#' :: 'I' :: 'N' :: 'F' :: r => (true, r)
    | r => (false, r)
  let ty? := floatSuffixTy sfx
  let fmt := (ty?.bind Ty.fmt?).getD .single
  let badSuffix := ty?.isNone
  if isInf then
    let d := lexDiags ++ (if badSuffix then [39999] else [])
    ⟨true, .floatLit, d, some (ty?.getD .float), fmt.infBits⟩
  else
  -- parse the number part
  let parsed : Option ((Nat × Nat) × Bool) :=
    if hex then
      let ((a, b, e), r) := hexNumber number
      if !r.isEmpty then none else
      let m := digitsVal 16 (a ++ b)
      let e' := max (-5000) (min 5000 (e - 4 * (b.length : Int)))
      let (p, q) := pow2 e'
      some ((m * p, q), true)
    else
      match fastFloat number with
      | some ((a, b, e), []) =>
        let m := digitsVal 10 (a ++ b)
        let ds := a.length + b.length
        let e' := max (-(1200 + (ds : Int))) (min 1200 (e - (b.length : Int)))
        some ((if e' ≥ 0 then (m * 10 ^ e'.toNat, 1) else (m, 10 ^ (-e').toNat)), false)
      | _ => none
  match parsed with
  | none => ⟨true, .floatLit, lexDiags ++ [39999], ty?, 0⟩
  | some ((n, d), isHex) =>
    if badSuffix then ⟨true, .floatLit, lexDiags ++ [39999], none, 0⟩ else
    let t := ty?.getD .float
    let bits :=
      if isHex then roundBits fmt .towardZero n d
      else if t == .half then
        -- decimal -> double (fast_float) -> half (`_truncateDouble`, round to nearest)
        let db := roundBits .double .nearestEven n d
        match decodeBits .double db with
        | some (a, b) => roundBits .half .nearestEven a b
        | none => Fmt.half.infBits
      else roundBits fmt .nearestEven n d
    let isInfR : Bool := bits == fmt.infBits
    let flushed : Bool := n != 0 && bits == 0
    -- Hex path (lines 1301-1324): out-of-range is decided on the double that
    -- `_hexFloatLiteralToDouble` returns, or by truncation to zero; a value that
    -- only overflows the narrower type becomes infinity through `_truncateDouble`
    -- and is reported as precision lost (40019), not as unrepresentable.
    let dbl := roundBits .double .towardZero n d
    let hexOor : Bool := dbl == Fmt.double.infBits || flushed
    let hexLost : Bool := (match decodeBits fmt bits with
      | some (a, b) => a * d != n * b
      | none => dbl != Fmt.double.infBits)
    let w :=
      if isHex then (if hexOor then (if dbl == Fmt.double.infBits then [40009] else [40010])
                     else if hexLost then [40019] else [])
      else if isInfR then [40009] else if flushed then [40010] else []
    ⟨true, .floatLit, lexDiags ++ w, some t, bits⟩

/-- The front end on a whole spelling `s`, optionally preceded by unary minus. -/
def outcome (s : List Char) (neg : Bool := false) : Outcome :=
  let (k, st) := lexToken ⟨s, []⟩
  let one := st.rest.isEmpty && k != .notNumber
  let tokText := s.take (s.length - st.rest.length)
  let o := match k with
    | .intLit => intOutcome tokText neg st.diags
    | .floatLit =>
        let o := floatOutcome tokText st.diags
        -- unary minus on a float flips the sign bit; the harness compares magnitudes
        o
    | .notNumber => ⟨false, .notNumber, [], none, 0⟩
  { o with oneToken := one }

/-! ### Character literals -/

/-- `_parseHexNumber` (1401-1435): up to `maxDigits` hex digits, 32-bit value,
overflow when a digit is shifted out. -/
def parseHex (maxDigits : Nat) : List Char → Nat → Nat → Bool → Nat × Nat × Bool × List Char
  | [], v, n, o => (v, n, o, [])
  | c :: r, v, n, o =>
    if n < maxDigits && isHex c then
      parseHex maxDigits r ((v * 16 + hexVal c) % 2 ^ 32) (n + 1) (o || v ≥ 0x10000000)
    else (v, n, o, c :: r)

/-- `_decodeStringEscape` (1443-1661) after the backslash; `none` is the -1 failure. -/
def escape : List Char → Option Nat × List Char
  | [] => (none, [])
  | c :: r =>
    match c with
    | '\'' => (some 39, r) | '"' => (some 34, r) | '\\' => (some 92, r) | '?' => (some 63, r)
    | 'a' => (some 7, r) | 'b' => (some 8, r) | 'f' => (some 12, r) | 'n' => (some 10, r)
    | 'r' => (some 13, r) | 't' => (some 9, r) | 'v' => (some 11, r)
    | 'x' =>
        match r with
        | '{' :: r2 =>
          let (v, n, o, r3) := parseHex 255 r2 0 0 false
          match r3 with
          | '}' :: r4 => (if n == 0 || o then none else some v, r4)
          | _ => (none, r3)
        | _ =>
          let (v, n, o, r3) := parseHex 255 r 0 0 false
          (if n == 0 || o then none else some v, r3)
    | 'u' =>
        match r with
        | '{' :: r2 =>
          let (v, n, o, r3) := parseHex 255 r2 0 0 false
          match r3 with
          | '}' :: r4 => (if n == 0 || o then none else some v, r4)
          | _ => (none, r3)
        | _ =>
          let (v, n, _, r3) := parseHex 4 r 0 0 false
          (if n == 4 then some v else none, r3)
    | 'U' =>
        let (v, n, _, r3) := parseHex 8 r 0 0 false
        (if n == 8 then some v else none, r3)
    | _ =>
      if '0' ≤ c && c ≤ '7' then
        let ds := ((c :: r).takeWhile (fun c => '0' ≤ c && c ≤ '7')).take 3
        (some (digitsVal 8 ds), (c :: r).drop ds.length)
      else (none, r)

/-- `getCharLiteralValue` (1663-1728) on a spelling with both quotes. -/
def charLit (s : List Char) : Option Nat :=
  if s.length < 3 then none else
  let inner := (s.drop 1).take (s.length - 2)
  match inner with
  | '\\' :: e =>
      match escape e with
      | (some v, []) => some v
      | _ => none
  | [c] => some c.toNat
  | _ => none

end Impl
end Slang.Lex

/-
Meaning of the `Printf` instruction (slang-ir-insts.lua:1647, `Printf(format, args)`).

Source: the core-module declaration of `printf` (`source/slang/hlsl.meta.slang:15434-15452`):
"The function maps to `printf` for HLSL, CPU and CUDA targets". We therefore give `Printf`
the meaning of C `printf` (C17 7.21.6.1) for the conversions `d i u x X o c s f F e E g G %`,
the flags `- + space 0 #`, field width, precision, and the length modifiers `hh h l ll`.
Floating-point output is computed exactly from the binary value and rounded to nearest,
ties to even (what glibc and Apple libc do in the default rounding mode).

Argument handling follows C's default argument promotions: an integer argument is read as an
`int` (or `long long` with `ll`, `long` = 64 bits with `l` on LP64 hosts), a `float` is
promoted to `double`. A mismatch between conversion and argument type is undefined in C; we
format the value anyway and report a note.

In the IR the variadic arguments arrive as one `makeStruct` of a tuple type (the second operand
of `Printf`); the interpreter passes the tuple's fields in order.
-/
import Slang.IR.Ops

namespace Slang.IR.Printf

open Slang.IR

structure Spec where
  flags : List Char := []
  width : Option Nat := none
  prec : Option Nat := none
  len : String := ""
  conv : Char := ' '
  deriving Repr, Inhabited

/-! ## Exact decimal conversion of doubles -/

def decompose := FloatBits.decompose

/-- Round `num / den` to the nearest integer, ties to even. -/
def roundHalfEven (num den : Nat) : Nat :=
  let q := num / den
  let r := num % den
  if 2 * r > den then q + 1
  else if 2 * r < den then q
  else if q % 2 == 0 then q else q + 1

/-- `|x| * 10^k` as an exact fraction `(num, den)`. -/
def scaled (m : Nat) (e : Int) (k : Int) : Nat × Nat :=
  let num0 := m * (if e ≥ 0 then 2 ^ e.toNat else 1)
  let den0 := if e < 0 then 2 ^ e.natAbs else 1
  if k ≥ 0 then (num0 * 10 ^ k.toNat, den0) else (num0, den0 * 10 ^ k.natAbs)

def padLeft (s : String) (n : Nat) (c : Char) : String :=
  String.ofList (List.replicate (n - s.length) c) ++ s

/-- Digits of `|x|` in `%f` style with precision `p` (no sign). -/
def fixedDigits (m : Nat) (e : Int) (p : Nat) (alt : Bool) : String :=
  let (num, den) := scaled m e p
  let n := roundHalfEven num den
  let s := padLeft (toString n) (p + 1) '0'
  let ip := s.take (s.length - p) |>.toString
  let fp := s.drop (s.length - p) |>.toString
  if p == 0 then (if alt then ip ++ "." else ip) else ip ++ "." ++ fp

/-- Decimal exponent `k` with `10^k ≤ |x| < 10^(k+1)` for `x ≠ 0`. -/
def decExponent (m : Nat) (e : Int) : Int :=
  let (num, den) := scaled m e 0
  let k0 : Int := (toString num).length - (toString den).length
  -- adjust: `10^k ≤ num/den` iff `10^k * den ≤ num` (for k ≥ 0) etc.
  let le (k : Int) : Bool :=
    if k ≥ 0 then 10 ^ k.toNat * den ≤ num else den ≤ num * 10 ^ k.natAbs
  if le k0 then (if le (k0 + 1) then k0 + 1 else k0) else k0 - 1

/-- `%e` mantissa digits (`d.ddd`) and exponent for precision `p`, `x ≠ 0`. -/
def sciParts (m : Nat) (e : Int) (p : Nat) : Nat × Int :=
  let k := decExponent m e
  let (num, den) := scaled m e ((p : Int) - k)
  let n := roundHalfEven num den
  if n ≥ 10 ^ (p + 1) then
    let (num, den) := scaled m e ((p : Int) - (k + 1))
    (roundHalfEven num den, k + 1)
  else (n, k)

def expString (k : Int) (upper : Bool) : String :=
  (if upper then "E" else "e") ++ (if k < 0 then "-" else "+") ++ padLeft (toString k.natAbs) 2 '0'

def sciString (m : Nat) (e : Int) (p : Nat) (alt upper : Bool) : String :=
  let (n, k) := if m == 0 then (0, 0) else sciParts m e p
  let s := padLeft (toString n) (p + 1) '0'
  let mant := (s.take 1).toString ++ (if p > 0 || alt then "." else "") ++ (s.drop 1).toString
  mant ++ expString k upper

def stripZeros (s : String) : String :=
  if s.contains '.' then
    let t := String.ofList (s.toList.reverse.dropWhile (· == '0')).reverse
    if t.endsWith "." then (t.dropEnd 1).toString else t
  else s

def generalString (m : Nat) (e : Int) (p : Nat) (alt upper : Bool) : String :=
  let P := if p == 0 then 1 else p
  let X : Int := if m == 0 then 0 else (sciParts m e (P - 1)).2
  if (P : Int) > X ∧ X ≥ -4 then
    let s := fixedDigits m e (P - 1 - X).toNat alt
    if alt then s else stripZeros s
  else
    let s := sciString m e (P - 1) alt upper
    if alt then s
    else
      match s.splitOn (if upper then "E" else "e") with
      | [a, b] => stripZeros a ++ (if upper then "E" else "e") ++ b
      | _ => s

/-! ## Conversions -/

def applyWidth (sp : Spec) (sign : String) (body : String) (zeroOk : Bool) : String :=
  let w := sp.width.getD 0
  let len := sign.length + body.length
  if len ≥ w then sign ++ body
  else if sp.flags.contains '-' then sign ++ body ++ String.ofList (List.replicate (w - len) ' ')
  else if sp.flags.contains '0' && zeroOk then sign ++ padLeft body (w - sign.length) '0'
  else padLeft (sign ++ body) w ' '

def signOf (sp : Spec) (neg : Bool) : String :=
  if neg then "-" else if sp.flags.contains '+' then "+" else if sp.flags.contains ' ' then " " else ""

def formatFloat (sp : Spec) (x : Float) : String :=
  let upper := sp.conv.isUpper
  let (neg, m, e) := decompose x
  if x.isNaN then applyWidth sp "" (if upper then "NAN" else "nan") false
  else if x.isInf then applyWidth sp (signOf sp neg) (if upper then "INF" else "inf") false
  else
    let p := sp.prec.getD 6
    let alt := sp.flags.contains '#'
    let body := match sp.conv.toLower with
      | 'f' => fixedDigits m e p alt
      | 'e' => sciString m e p alt upper
      | _ => generalString m e p alt upper
    applyWidth sp (signOf sp neg) body true

def natToBase (b : Nat) (upper : Bool) (n : Nat) : String :=
  let digits := if upper then "0123456789ABCDEF" else "0123456789abcdef"
  let rec go (fuel n : Nat) (acc : List Char) : List Char :=
    match fuel with
    | 0 => acc
    | f+1 =>
      let acc := (digits.toList.getD (n % b) '0') :: acc
      if n < b then acc else go f (n / b) acc
  String.ofList (go 70 n [])

/-- Width in bits that C reads for an integer conversion with length modifier `len`. -/
def readWidth (len : String) : Nat :=
  match len with
  | "hh" => 8 | "h" => 16 | "l" | "ll" | "j" | "z" | "t" => 64 | _ => 32

def formatInt (sp : Spec) (v : Int) : String :=
  let w := readWidth sp.len
  let bits := BitVec.ofInt w v
  let signed := sp.conv == 'd' || sp.conv == 'i'
  let (neg, mag) : Bool × Nat :=
    if signed then (bits.toInt < 0, bits.toInt.natAbs) else (false, bits.toNat)
  let digits := match sp.conv with
    | 'x' => natToBase 16 false mag | 'X' => natToBase 16 true mag
    | 'o' => natToBase 8 false mag
    | _ => toString mag
  let digits := match sp.prec with
    | some 0 => if mag == 0 then "" else digits
    | some p => padLeft digits p '0'
    | none => digits
  let digits :=
    if sp.flags.contains '#' then
      match sp.conv with
      | 'x' => if mag == 0 then digits else "0x" ++ digits
      | 'X' => if mag == 0 then digits else "0X" ++ digits
      | 'o' => if digits.startsWith "0" then digits else "0" ++ digits
      | _ => digits
    else digits
  applyWidth sp (if signed then signOf sp neg else "") digits sp.prec.isNone

/-- The integer C sees for an integer argument after the default promotions. -/
def promotedInt? : Val → Option (Int × Nat)
  | .int w s v => some (intValue s v, w)
  | .bool b => some (if b then 1 else 0, 1)
  | _ => none

/-! ## Format-string walk -/

partial def parseSpec (cs : List Char) (sp : Spec) : Option (Spec × List Char) :=
  match cs with
  | c :: rest =>
    if sp.width.isNone && sp.prec.isNone && sp.len.isEmpty && ['-', '+', ' ', '0', '#'].contains c then
      parseSpec rest { sp with flags := sp.flags ++ [c] }
    else if c.isDigit && sp.prec.isNone && sp.len.isEmpty then
      let d := c.toNat - '0'.toNat
      parseSpec rest { sp with width := some (sp.width.getD 0 * 10 + d) }
    else if c == '.' && sp.prec.isNone && sp.len.isEmpty then
      let ds := rest.takeWhile Char.isDigit
      let p := ds.foldl (fun a d => a * 10 + (d.toNat - '0'.toNat)) 0
      parseSpec (rest.drop ds.length) { sp with prec := some p }
    else if ['h', 'l', 'j', 'z', 't', 'L'].contains c then
      parseSpec rest { sp with len := sp.len.push c }
    else some ({ sp with conv := c }, rest)
  | [] => none

/-- Result of formatting: the text and notes about C undefined behaviour hit on the way. -/
partial def format (fmt : List Char) (args : List Val) (out : String) (notes : List String) :
    Except String (String × List String) :=
  match fmt with
  | [] =>
    let notes := if args.isEmpty then notes else notes ++ ["printf: more arguments than conversions"]
    .ok (out, notes)
  | '%' :: rest =>
    match parseSpec rest {} with
    | none => .ok (out, notes ++ ["printf: format ends inside a conversion"])
    | some (sp, rest) =>
      if sp.conv == '%' then format rest args (out.push '%') notes
      else match args with
      | [] => .ok (out, notes ++ ["printf: fewer arguments than conversions (C undefined)"])
      | a :: args =>
        match sp.conv with
        | 'd' | 'i' | 'u' | 'x' | 'X' | 'o' | 'c' =>
          match promotedInt? a with
          | some (v, w) =>
            let rw := readWidth sp.len
            let notes := if w > 32 && rw < w then
                notes ++ [s!"printf: %{sp.len}{sp.conv} reads {rw} bits of a {w}-bit argument (C undefined)"]
              else notes
            if sp.conv == 'c' then
              format rest args (out ++ applyWidth sp "" (Char.ofNat (BitVec.ofInt 8 v).toNat).toString false) notes
            else format rest args (out ++ formatInt sp v) notes
          | none => .error s!"printf: %{sp.conv} with a non-integer argument"
        | 'f' | 'F' | 'e' | 'E' | 'g' | 'G' =>
          match a.toDouble? with
          | some x => format rest args (out ++ formatFloat sp x) notes
          | none => .error s!"printf: %{sp.conv} with a non-float argument"
        | 's' =>
          match a with
          | .str s =>
            let s := match sp.prec with | some p => (s.take p).toString | none => s
            format rest args (out ++ applyWidth sp "" s false) notes
          | _ => .error "printf: %s with a non-string argument"
        | c => .error s!"printf: unsupported conversion %{c}"
  | c :: rest => format rest args (out.push c) notes

end Slang.IR.Printf

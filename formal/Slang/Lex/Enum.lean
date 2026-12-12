/-
Bounded enumeration of literal spellings: every spelling over a small alphabet
on which the spec model and the implementation model disagree is explained by
one of four syntactic families. Closed by `decide +kernel` (kernel evaluation;
no `native_decide`, no `bv_decide`).
-/
import Slang.Lex.Spec
import Slang.Lex.Impl

namespace Slang.Lex
namespace Thm

/-! ## 2. Bounded enumeration over spellings -/

/-- All spellings over `alpha` of length at most `n` (each level is built once). -/
def strsGo (alpha : List Char) : Nat → List (List Char) → List (List Char) → List (List Char)
  | 0, cur, acc => acc ++ cur
  | n + 1, cur, acc => strsGo alpha n (cur.flatMap (fun s => alpha.map (fun c => s ++ [c]))) (acc ++ cur)

def strs (alpha : List Char) (n : Nat) : List (List Char) := strsGo alpha n [[]] []

/-- The two models agree on a spelling: both reject it, or both accept it with
the same type and the same value bits. -/
def agree (s : List Char) : Bool :=
  let i := Impl.outcome s
  match Spec.outcome s with
  | none => !i.accepted
  | some (t, b, _) => i.accepted && i.ty == some t && i.bits == b

def isRadixPrefix (s : List Char) : Bool :=
  match s with
  | '0' :: x :: _ => x == 'x' || x == 'X' || x == 'b' || x == 'B'
  | _ => false

/-- Family A: a radix prefix with no digit after it (`0x`, `0xu`, `0bll`). -/
def famEmptyRadix (s : List Char) : Bool :=
  isRadixPrefix s && !((s.drop 2).head?.any (fun c => isHex c || c == '.'))

/-- Family B: a decimal float written with a leading `0` and another digit
(`08.`, `00.8`, `01e1`), which the lexer reads in base 8. -/
def famLeadingZeroFloat (s : List Char) : Bool :=
  match s with
  | '0' :: d :: _ => isDec d && (Spec.floatLit s).isSome
  | _ => false

/-- Family C: a hexadecimal float with no exponent, or with no significand digit
(`0x1.`, `0x.8`, `0x.`, `0x.p1`, `0x#INF`). -/
def famHexNoExpOrDigits (s : List Char) : Bool :=
  match s with
  | '0' :: x :: r =>
      (x == 'x' || x == 'X') &&
      ((r.contains '.' && !(r.contains 'p' || r.contains 'P' || r.contains '#')) ||
       !(r.takeWhile (· != 'p')).any isHex)
  | _ => false

/-- Family D: an underscore anywhere in the literal. -/
def famUnderscore (s : List Char) : Bool := s.contains '_'

def explained (s : List Char) : Bool :=
  famEmptyRadix s || famLeadingZeroFloat s || famHexNoExpOrDigits s || famUnderscore s

def alpha1 : List Char := ['0', '1', '8', 'x', 'b', '.', 'e', 'u', 'l', 'p', 'f', '_', 'z']

/-- Every spelling of length ≤ 4 over 13 characters on which the models
disagree belongs to one of the four families above. -/
theorem disagreements_explained_len4 :
    ((strs alpha1 4).filter (fun s => !agree s && !explained s)).isEmpty = true := by
  decide +kernel

def alphaInf : List Char := ['0', '1', 'x', '.', '#', 'I', 'N', 'F']

/-- The same with `#INF` spellings up to length 5. -/
theorem disagreements_explained_inf_len5 :
    ((strs alphaInf 5).filter (fun s => !agree s && !explained s)).isEmpty = true := by
  decide +kernel

/-- Without underscores the disagreement set up to length 3 is exactly this list. -/
theorem disagreements_len3_exact :
    (((strs alpha1 3).filter (fun s => !famUnderscore s && !agree s)).map String.ofList) =
      ["0x", "0b", "08.", "0x.", "0xu", "0xl", "0xz", "0bu", "0bl", "0bz"] := by
  decide +kernel

end Thm
end Slang.Lex

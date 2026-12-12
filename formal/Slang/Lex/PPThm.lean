/-
Theorems comparing Slang's `#if` evaluator (model `PP.Impl`, transcribed from
slang-preprocessor.cpp:2979-3326 and slang-string.cpp:268-273) with the C rules
(model `PP.C`, C11 6.10.1 and 6.5). All closed by `decide +kernel`.
Each witness was also run through `slangc -E` and `clang -E` (see lex_diff.py).
-/
import Slang.Lex.PP
import Slang.Lex.Impl

namespace Slang.Lex
namespace PP
namespace Thm

/-- `cmpIf` on an explicit token list (the kernel does not evaluate `String.splitOn`). -/
def cmpT (ts : List Tok) : (Bool × Bool) × Option Bool :=
  let (v, ds) := Impl.evalIf ts
  ((v != 0, ds.any (fun d => d == 15201 || d == 15202 || d == 15103)), C.evalIf ts)

def digit : Int → String
  | 0 => "0" | 1 => "1" | 2 => "2" | _ => "3"

/-! ## 1. Operator precedence: `^` binds looser than `|` -/

/-- slang-preprocessor.cpp:3176-3179 gives `|` precedence 4 and `^` precedence 3;
C has `&` > `^` > `|` (C11 6.5.10-6.5.12). -/
theorem prec_xor_or : cmpT [.num "1", .op .bor, .num "1", .op .bxor, .num "1"] = ((false, false), some true) := by decide +kernel

/-- For all small operands Slang computes `a | b ^ c` as `(a | b) ^ c`. -/
theorem xor_or_grouping :
    (([0, 1, 2, 3].flatMap fun a => [0, 1, 2, 3].flatMap fun b => [0, 1, 2, 3].map fun c =>
      (Impl.evalIf [.num (digit a), .op .bor, .num (digit b), .op .bxor, .num (digit c)]).1 ==
        bitXor (bitOr a b) c).all id) = true := by
  decide +kernel

def seqs (alpha : List Tok) : Nat → List (List Tok) → List (List Tok) → List (List Tok)
  | 0, cur, acc => acc ++ cur
  | n + 1, cur, acc => seqs alpha n (cur.flatMap (fun s => alpha.map (fun c => s ++ [c]))) (acc ++ cur)

/-- Both evaluators accept the line without error and disagree on its truth. -/
def valueDiffer (ts : List Tok) : Bool :=
  let (v, ds) := Impl.evalIf ts
  match C.evalIf ts with
  | some b => ds.isEmpty && (v != 0) != b
  | none => false

def A1 : List Tok := [.num "1", .num "2", .op .add, .op .mul,
  .op .band, .op .bor, .op .bxor, .op .land]

/-- Over 8 tokens (small literals and the operators `+ * & | ^ &&`),
every line of at most 5 tokens that both evaluators accept gets the same truth
value, except lines that mix `^` and `|`. -/
theorem only_xor_or_differs_len5 :
    ((seqs A1 5 [[]] []).filter (fun ts =>
      valueDiffer ts && !(ts.contains (.op .bxor) && ts.contains (.op .bor)))).isEmpty = true := by
  decide +kernel

/-! ## 2. Short-circuit operands are evaluated -/

/-- One side reports an error and the other does not. -/
def errorDiffer (ts : List Tok) : Bool :=
  let se := !(Impl.evalIf ts).2.isEmpty
  match C.evalIf ts with
  | some _ => se
  | none => !se

def A2 : List Tok := [.num "0", .num "1", .op .div, .op .land, .op .lor, .lp, .rp]

/-- Over `0 1 / && || ( )` and up to 5 tokens, whenever exactly one side
reports an error it is Slang, on a line C accepts, and the line contains `&&`
or `||`: Slang diagnoses a division by zero inside an operand that C does not
evaluate. -/
theorem short_circuit_only_len5 :
    ((seqs A2 5 [[]] []).filter (fun ts =>
      errorDiffer ts &&
      !((C.evalIf ts).isSome && (ts.contains (.op .land) || ts.contains (.op .lor))))).isEmpty
      = true := by
  decide +kernel

theorem short_circuit_witness : cmpT [.num "0", .op .land, .lp, .num "1", .op .div, .num "0", .rp] = ((false, true), some false) := by
  decide +kernel

/-! ## 3. Missing operators -/

theorem no_ternary : cmpT [.num "1", .question, .num "2", .colon, .num "0"] = ((true, true), some true) := by decide +kernel
theorem no_unary_plus : cmpT [.op .add, .num "1"] = ((false, true), some true) := by decide +kernel

/-! ## 4. Integer literals in `#if` -/

/-- `stringToInt` only recognises a lower-case `0x`; `0X10` reads as decimal `0`. -/
theorem upper_hex_prefix : cmpT [.num "0X10", .op .eq, .num "16"] = ((false, false), some true) := by decide +kernel
/-- Binary literals, which the Slang lexer accepts elsewhere, read as `0`. -/
theorem binary_literal : cmpT [.num "0b11", .op .eq, .num "3"] = ((false, false), some true) := by decide +kernel
/-- Values are 32-bit: `0x100000000` truncates to 0 and `2147483647 + 1` wraps. -/
theorem width32 : cmpT [.num "0x100000000"] = ((false, false), some true) ∧
    cmpT [.num "2147483647", .op .add, .num "1", .op .gt, .num "0"] = ((false, false), some true) := by decide +kernel
/-- No unsigned arithmetic: `-1 > 0u` is false in Slang, true in C. -/
theorem no_unsigned : cmpT [.op .sub, .num "1", .op .gt, .num "0u"] = ((false, false), some true) := by decide +kernel

/-- `010` is 10 in `#if` but 8 in ordinary code: the same spelling gets two
values inside the same compiler (stringToInt is base 10; the lexer's
`_readOptionalBase` makes it octal). C gives 8 in both places. -/
theorem octal_two_values :
    Impl.stringToInt "010" = 10 ∧ (Slang.Lex.Impl.outcome "010".toList).bits = 8 ∧
    C.lit "010" = some ⟨8, false⟩ := by
  decide +kernel

end Thm
end PP
end Slang.Lex

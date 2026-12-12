/-
`#if` expression evaluation: Slang's preprocessor against the C rules.

The Slang spec says nothing about `#if` expressions (preprocessor.md lists the
directive and stops; the user guide, docs/user-guide/02-conventional-features.md:642-658,
says only "C-style preprocessor"). The reference here is therefore C11 6.10.1p4
and 6.5: operands are `intmax_t`/`uintmax_t` (64-bit), the usual arithmetic
conversions apply, `?:` exists, and `&&`, `||` and `?:` do not evaluate the
operand they skip (so a division by zero there is not an error; clang -E agrees).

The implementation model transcribes source/slang/preprocessor/slang-preprocessor.cpp:
  2979        `typedef int PreprocessorExpressionValue`
  2986-3123   `ParseAndEvaluateUnaryExpression` (unary `-`, `!`, `~`, parentheses,
              integer literals through `stringToInt`, identifiers as 0)
  3127-3185   `GetInfixOpPrecedence`
  3189-3261   `EvaluateInfixOp` (division by zero diagnosed, result 0)
  3268-3326   `ParseAndEvaluateInfixExpressionWithPrecedence`, `_parseAndEvaluateExpression`
and source/core/slang-string.cpp:268-273 `stringToInt`:
  `(int)strtoll(s, NULL, s.startsWith("0x") ? 16 : 10)`.

Signed overflow and over-wide shifts are undefined in the C++ that implements
the evaluator; the model wraps modulo 2^32 and reduces shift counts modulo 32,
which is what the arm64 build was observed to do.
-/
import Slang.Lex.Basic

namespace Slang.Lex
namespace PP

/-- Bitwise operations on the 64-bit two's complement patterns of two integers. -/
def pat (x : Int) : Nat := (x % 18446744073709551616).toNat
def bitAnd (x y : Int) : Int := ((pat x) &&& (pat y) : Nat)
def bitOr (x y : Int) : Int := ((pat x) ||| (pat y) : Nat)
def bitXor (x y : Int) : Int := ((pat x) ^^^ (pat y) : Nat)

inductive Op where
  | mul | div | mod | add | sub | shl | shr | lt | gt | le | ge | eq | ne
  | band | bor | bxor | land | lor
  deriving DecidableEq, Repr

inductive Tok where
  | num (spelling : String)
  | op (o : Op)
  | not | bnot | lp | rp | question | colon
  | ident
  deriving DecidableEq, Repr

/-! ## Implementation model -/
namespace Impl

def wrap32 (x : Int) : Int :=
  let m := x % 4294967296
  if m ≥ 2147483648 then m - 4294967296 else m

/-- `strtoll(s, NULL, base)` on the accepted prefix, saturating, then `(int)`. -/
def strtoll (base : Nat) (s : List Char) : Int :=
  let ok (c : Char) : Bool := if base == 16 then isHex c else isDec c
  let ds := s.takeWhile ok
  let v := digitsVal base ds
  let v := min v 9223372036854775807
  wrap32 v

/-- `stringToInt` (slang-string.cpp:268-273). -/
def stringToInt (s : String) : Int :=
  match s.toList with
  | '0' :: 'x' :: r => strtoll 16 r
  | l => strtoll 10 l

/-- `GetInfixOpPrecedence` (slang-preprocessor.cpp:3127-3185). -/
def prec : Op → Int
  | .mul | .div | .mod => 10
  | .add | .sub => 9
  | .shl | .shr => 8
  | .lt | .gt | .le | .ge => 7
  | .eq | .ne => 6
  | .band => 5
  | .bor => 4
  | .bxor => 3
  | .land => 2
  | .lor => 1

def precOf : Option Tok → Int
  | some (.op o) => prec o
  | _ => -1

def b2i (b : Bool) : Int := if b then 1 else 0

/-- Diagnostics: 15201 syntax error, 15202 division by zero, 15103 trailing tokens. -/
structure St where
  toks : List Tok
  diags : List Nat
  deriving Repr

/-- `EvaluateInfixOp` (3189-3261) on 32-bit ints. -/
def evalOp (o : Op) (l r : Int) (st : St) : Int × St :=
  match o with
  | .mul => (wrap32 (l * r), st)
  | .div => if r = 0 then (0, { st with diags := st.diags ++ [15202] }) else (wrap32 (l.tdiv r), st)
  | .mod => if r = 0 then (0, { st with diags := st.diags ++ [15202] }) else (wrap32 (l.tmod r), st)
  | .add => (wrap32 (l + r), st)
  | .sub => (wrap32 (l - r), st)
  | .shl => (wrap32 (l * 2 ^ (r % 32).toNat), st)
  | .shr => (wrap32 (l / 2 ^ (r % 32).toNat), st)
  | .lt => (b2i (l < r), st) | .gt => (b2i (l > r), st)
  | .le => (b2i (l ≤ r), st) | .ge => (b2i (l ≥ r), st)
  | .eq => (b2i (l == r), st) | .ne => (b2i (l != r), st)
  | .band => (wrap32 (bitAnd l r), st)
  | .bor => (wrap32 (bitOr l r), st)
  | .bxor => (wrap32 (bitXor l r), st)
  | .land => (b2i (l != 0 && r != 0), st)
  | .lor => (b2i (l != 0 || r != 0), st)

mutual
/-- `ParseAndEvaluateUnaryExpression` (2986-3123). -/
def unary : Nat → St → Int × St
  | 0, st => (0, st)
  | fuel + 1, st =>
    match st.toks with
    | [] => (0, { st with diags := st.diags ++ [15201] })
    | t :: rest =>
      let st := { st with toks := rest }
      match t with
      | .op .sub => let (v, st) := unary fuel st; (wrap32 (-v), st)
      | .not => let (v, st) := unary fuel st; (b2i (v == 0), st)
      | .bnot => let (v, st) := unary fuel st; (wrap32 (-v - 1), st)
      | .lp =>
        let (v, st) := expr fuel st
        match st.toks with
        | .rp :: r => (v, { st with toks := r })
        | _ => (v, { st with diags := st.diags ++ [15201] })
      | .num s => (stringToInt s, st)
      | .ident => (0, st)
      | _ => (0, { st with diags := st.diags ++ [15201] })

/-- `ParseAndEvaluateInfixExpressionWithPrecedence` (3268-3315). -/
def infixLoop : Nat → Int → Int → St → Int × St
  | 0, left, _, st => (left, st)
  | fuel + 1, left, p, st =>
    match st.toks with
    | .op o :: rest =>
      if prec o < p then (left, st) else
      let (right, st) := unary fuel { st with toks := rest }
      let (right, st) := inner fuel (prec o) right st
      let (v, st) := evalOp o left right st
      infixLoop fuel v p st
    | _ => (left, st)

/-- The inner loop at 3292-3308: absorb operators of strictly higher precedence. -/
def inner : Nat → Int → Int → St → Int × St
  | 0, _, right, st => (right, st)
  | fuel + 1, opP, right, st =>
    let rp := precOf st.toks.head?
    if rp ≤ opP then (right, st) else
    let (right, st) := infixLoop fuel right rp st
    inner fuel opP right st

/-- `_parseAndEvaluateExpression` (3318-3326). -/
def expr : Nat → St → Int × St
  | 0, st => (0, st)
  | fuel + 1, st =>
    let (v, st) := unary fuel st
    infixLoop fuel v 0 st
end

/-- The directive: value, and diagnostics including 15103 for leftover tokens. -/
def evalIf (ts : List Tok) : Int × List Nat :=
  let (v, st) := expr (4 * ts.length + 8) ⟨ts, []⟩
  (v, st.diags ++ (if st.toks.isEmpty then [] else [15103]))

end Impl

/-! ## C reference (C11 6.10.1, 6.5) -/
namespace C

/-- A value: 64-bit two's complement integer with a signedness flag. -/
structure V where
  v : Int
  u : Bool
  deriving DecidableEq, Repr

def wrap64 (x : Int) : Int := x % 18446744073709551616
def asS (x : Int) : Int := let m := wrap64 x; if m ≥ 9223372036854775808 then m - 18446744073709551616 else m
def norm (x : Int) (u : Bool) : V := ⟨if u then wrap64 x else asS x, u⟩

/-- An integer literal in `#if` (C11 6.4.4.1): decimal, octal (`0` prefix),
hex (`0x`/`0X`); suffixes `u`/`l`/`ll` in any case; binary `0b` as the C23
extension clang accepts. A decimal literal is signed unless too large; others
become unsigned when they exceed `INTMAX_MAX`. -/
def lit (s : String) : Option V :=
  let l := s.toList
  let (base, r) := match l with
    | '0' :: 'x' :: r | '0' :: 'X' :: r => (16, r)
    | '0' :: 'b' :: r | '0' :: 'B' :: r => (2, r)
    | '0' :: r => (8, r)
    | r => (10, r)
  let ds := r.takeWhile (fun c => if base == 16 then isHex c else isDec c)
  if base != 8 && ds.isEmpty then none else
  if ds.any (fun c => hexVal c ≥ base) then none else
  let sfx := r.drop ds.length
  let okSfx := ["", "u", "U", "l", "L", "ul", "UL", "lu", "LU", "ll", "LL", "ull", "ULL", "llu", "LLU"]
  if !okSfx.contains (String.ofList sfx) then none else
  let v := digitsVal base ds
  if v ≥ 18446744073709551616 then none else
  let u := sfx.any (fun c => c == 'u' || c == 'U') || v ≥ 9223372036854775808
  some (norm v u)

inductive E where
  | lit (v : V)
  | neg (e : E) | not (e : E) | bnot (e : E)
  | bin (o : Op) (a b : E)
  | cond (c a b : E)
  | bad
  deriving Repr

def prec : Op → Nat
  | .mul | .div | .mod => 10
  | .add | .sub => 9
  | .shl | .shr => 8
  | .lt | .gt | .le | .ge => 7
  | .eq | .ne => 6
  | .band => 5
  | .bxor => 4
  | .bor => 3
  | .land => 2
  | .lor => 1

mutual
def primary : Nat → List Tok → E × List Tok
  | 0, ts => (.bad, ts)
  | fuel + 1, ts =>
    match ts with
    | .op .sub :: r => let (e, r) := primary fuel r; (.neg e, r)
    | .op .add :: r => primary fuel r
    | .not :: r => let (e, r) := primary fuel r; (.not e, r)
    | .bnot :: r => let (e, r) := primary fuel r; (.bnot e, r)
    | .lp :: r =>
      let (e, r) := cond fuel r
      match r with
      | .rp :: r => (e, r)
      | _ => (.bad, r)
    | .num s :: r => (match lit s with | some v => .lit v | none => .bad, r)
    | .ident :: r => (.lit ⟨0, false⟩, r)
    | _ => (.bad, ts)

/-- Precedence climbing over the binary operators, left-associative. -/
def binary : Nat → Nat → E → List Tok → E × List Tok
  | 0, _, l, ts => (l, ts)
  | fuel + 1, minP, l, ts =>
    match ts with
    | .op o :: r =>
      if prec o < minP then (l, ts) else
      let (rhs, r) := primary fuel r
      let (rhs, r) := climb fuel (prec o) rhs r
      binary fuel minP (.bin o l rhs) r
    | _ => (l, ts)

def climb : Nat → Nat → E → List Tok → E × List Tok
  | 0, _, e, ts => (e, ts)
  | fuel + 1, p, e, ts =>
    match ts with
    | .op o :: _ => if prec o > p then
                      let (e, ts) := binary fuel (prec o) e ts
                      climb fuel p e ts
                    else (e, ts)
    | _ => (e, ts)

/-- `conditional-expression` (C11 6.5.15), right-associative. -/
def cond : Nat → List Tok → E × List Tok
  | 0, ts => (.bad, ts)
  | fuel + 1, ts =>
    let (c, r) := primary fuel ts
    let (c, r) := binary fuel 1 c r
    match r with
    | .question :: r =>
      let (a, r) := cond fuel r
      match r with
      | .colon :: r => let (b, r) := cond fuel r; (.cond c a b, r)
      | _ => (.bad, r)
    | _ => (c, r)
end

def truthy (v : V) : Bool := v.v != 0

/-- Evaluation; `none` is an error (division by zero in an evaluated operand,
or a malformed expression). Unevaluated operands are never looked at. -/
def eval : E → Option V
  | .bad => none
  | .lit v => some v
  | .neg e => (eval e).map fun x => norm (-x.v) x.u
  | .not e => (eval e).map fun x => ⟨if truthy x then 0 else 1, false⟩
  | .bnot e => (eval e).map fun x => norm (-x.v - 1) x.u
  | .cond c a b => do
      let cv ← eval c
      if truthy cv then eval a else eval b
  | .bin .land a b => do
      let x ← eval a
      if !truthy x then pure ⟨0, false⟩ else
      let y ← eval b
      pure ⟨if truthy y then 1 else 0, false⟩
  | .bin .lor a b => do
      let x ← eval a
      if truthy x then pure ⟨1, false⟩ else
      let y ← eval b
      pure ⟨if truthy y then 1 else 0, false⟩
  | .bin o a b => do
      let x ← eval a
      let y ← eval b
      let u := x.u || y.u
      -- usual arithmetic conversions: both to uintmax_t if either is unsigned
      let xv := if u then wrap64 x.v else x.v
      let yv := if u then wrap64 y.v else y.v
      let b2v (b : Bool) : V := ⟨if b then 1 else 0, false⟩
      match o with
      | .mul => pure (norm (xv * yv) u)
      | .div => if yv = 0 then none else pure (norm (xv.tdiv yv) u)
      | .mod => if yv = 0 then none else pure (norm (xv.tmod yv) u)
      | .add => pure (norm (xv + yv) u)
      | .sub => pure (norm (xv - yv) u)
      | .shl => pure (norm (x.v * 2 ^ (y.v.toNat % 64)) x.u)
      | .shr => pure (norm ((if x.u then wrap64 x.v else x.v) / 2 ^ (y.v.toNat % 64)) x.u)
      | .lt => pure (b2v (xv < yv)) | .gt => pure (b2v (xv > yv))
      | .le => pure (b2v (xv ≤ yv)) | .ge => pure (b2v (xv ≥ yv))
      | .eq => pure (b2v (xv == yv)) | .ne => pure (b2v (xv != yv))
      | .band => pure (norm (bitAnd (wrap64 xv) (wrap64 yv)) u)
      | .bor => pure (norm (bitOr (wrap64 xv) (wrap64 yv)) u)
      | .bxor => pure (norm (bitXor (wrap64 xv) (wrap64 yv)) u)
      | .land | .lor => none

/-- The tree has no syntax error anywhere, including in operands that are not
evaluated (a syntax error is diagnosed whether or not the operand is evaluated). -/
def E.ok : E → Bool
  | .bad => false
  | .lit _ => true
  | .neg e | .not e | .bnot e => e.ok
  | .bin _ a b => a.ok && b.ok
  | .cond c a b => c.ok && a.ok && b.ok

/-- The directive's truth value, or `none` for an error. -/
def evalIf (ts : List Tok) : Option Bool :=
  let (e, r) := cond (4 * ts.length + 8) ts
  if !r.isEmpty || !e.ok then none else (eval e).map truthy

end C

/-- A tiny tokenizer for the test spellings (space-separated tokens). -/
def tok (s : String) : Tok :=
  match s with
  | "*" => .op .mul | "/" => .op .div | "%" => .op .mod | "+" => .op .add | "-" => .op .sub
  | "<<" => .op .shl | ">>" => .op .shr | "<" => .op .lt | ">" => .op .gt | "<=" => .op .le
  | ">=" => .op .ge | "==" => .op .eq | "!=" => .op .ne | "&" => .op .band | "|" => .op .bor
  | "^" => .op .bxor | "&&" => .op .land | "||" => .op .lor | "!" => .not | "~" => .bnot
  | "(" => .lp | ")" => .rp | "?" => .question | ":" => .colon
  | s => if s.toList.headD 'a' |> isDec then .num s else .ident

def toks (s : String) : List Tok := (s.splitOn " ").filter (· ≠ "") |>.map tok

/-- What each evaluator says of a `#if` line: Slang's truth value and whether it
reports an error, and C's truth value (`none` = error). -/
def cmpIf (s : String) : (Bool × Bool) × Option Bool :=
  let (v, ds) := Impl.evalIf (toks s)
  ((v != 0, ds.any (fun d => d == 15201 || d == 15202 || d == 15103)), C.evalIf (toks s))

end PP
end Slang.Lex

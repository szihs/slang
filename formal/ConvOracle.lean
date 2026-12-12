/-
conv-oracle: prints the predictions of the spec model (Slang.Conv.Spec) and the
implementation model (Slang.Conv.Impl) as JSON lines, one per query. The differential
harness formal/tools/conv_diff.py compiles the same queries with slangc and compares.
-/
import Slang.Conv.Impl
import Slang.Conv.Spec

open Slang.Conv Slang.Conv.Impl Slang.Conv.Spec

def q (s : String) : String := "\"" ++ s ++ "\""

def obj (kvs : List (String × String)) : String :=
  "{" ++ ", ".intercalate (kvs.map fun (k, v) => q k ++ ": " ++ v) ++ "}"

def strList (xs : List String) : String := "[" ++ ", ".intercalate (xs.map q) ++ "]"
def natList (xs : List Nat) : String := "[" ++ ", ".intercalate (xs.map toString) ++ "]"

/-- Literal operands used by the harness, with the token the harness writes. -/
def lits : List (String × Lit) :=
  [("1", .int 1 .i32), ("1u", .int 1 .u32), ("1ll", .int 1 .i64),
   ("1.0", .flt .f32), ("1.0f", .flt .f32), ("1.0h", .flt .f16),
   -- out-of-range and sign-changing literals for the literal-exemption rules
   ("200", .int 200 .i32), ("3000000000", .int 3000000000 .i64), ("0x8000", .int 32768 .i32),
   ("32768", .int 32768 .i32), ("300", .int 300 .i32), ("2049", .int 2049 .i32),
   ("4294967295", .int 4294967295 .i64), ("-1", .int (-1) .i32), ("-5", .int (-5) .i32),
   ("-200", .int (-200) .i32)]

inductive Operand where
  | var (s : Scalar)
  | lit (tok : String) (l : Lit)

def Operand.ty : Operand → Scalar
  | .var s => s
  | .lit _ l => l.ty

def Operand.tok : Operand → String
  | .var s => s.name
  | .lit t _ => t

def Operand.isLit : Operand → Bool
  | .var _ => false
  | .lit _ _ => true

/-- Warnings for coercing an operand to `to` at an argument site. -/
def opWarn (to : Scalar) : Operand → List Nat
  | .var s => coerceWarn to s
  | .lit _ l => match litVerdict to l with
    | .warn c => [c]
    | _ => []

def answerJson : Answer → String
  | .exact t => obj [("exact", q t.name)]
  | .oneOf ts => obj [("oneOf", strList (ts.map Scalar.name))]
  | .none => obj [("none", "true")]

def opResultJson (r : OpResult) (warns : List Nat) : String :=
  match r with
  | .ty t _ => obj [("type", q t.name), ("warns", natList warns)]
  | .error c => obj [("error", toString c)]

def operands : List Operand :=
  Scalar.all.map .var ++ (lits.take 6).map fun (t, l) => .lit t l

def binWarns (op : BinOp) (a b : Operand) : List Nat :=
  match op with
  | .shl => []
  | .land => opWarn .bool a ++ opWarn .bool b
  | _ =>
    let c := unify a.ty b.ty
    if c = .bool then [] else opWarn c a ++ opWarn c b

def main : IO Unit := do
  -- 1. scalar conversions `To y = x;`
  for fr in Scalar.all do
    for to in Scalar.all do
      let r := rule to fr
      IO.println <| obj [("kind", q "conv"), ("src", q "var"), ("from", q fr.name), ("to", q to.name),
        ("impl", q (varVerdict to fr).toString), ("cost", toString (cost to fr)),
        ("spec", q r.diag.toString), ("pending", match r.pending with | some n => toString n | none => "null"),
        ("literalExempt", if r.literalExempt then "true" else "false")]
  for (tok, l) in lits do
    for to in Scalar.all do
      let r := rule to l.ty
      IO.println <| obj [("kind", q "conv"), ("src", q tok), ("from", q l.ty.name), ("to", q to.name),
        ("impl", q (litVerdict to l).toString), ("cost", toString (litCost to l)),
        ("spec", q r.diag.toString), ("pending", match r.pending with | some n => toString n | none => "null"),
        ("literalExempt", if r.literalExempt then "true" else "false")]
  -- 2. overload pairs f(T1), f(T2) called with an S
  for s in operands do
    for t1 in Scalar.all do
      for t2 in Scalar.all do
        if Scalar.all.idxOf t1 < Scalar.all.idxOf t2 then
          let p := match s with
            | .var x => pickVar x t1 t2
            | .lit _ l => pickLit l t1 t2
          let ps := match p with | .first => "first" | .second => "second" | .ambiguous => "ambiguous"
          IO.println <| obj [("kind", q "ovl"), ("arg", q s.tok), ("isLit", if s.isLit then "true" else "false"),
            ("t1", q t1.name), ("t2", q t2.name), ("impl", q ps)]
  -- 3. binary operators
  for a in operands do
    for b in operands do
      if a.isLit && b.isLit then continue
      for op in BinOp.all do
        let r := binResult op a.ty b.ty
        IO.println <| obj [("kind", q "bin"), ("op", q op.sym), ("a", q a.tok), ("b", q b.tok),
          ("impl", opResultJson r (binWarns op a b)), ("spec", answerJson (binAnswer op a.ty b.ty))]
      -- ternary
      let r := selResult a.ty b.ty
      let w := match r with
        | .ty t _ => opWarn t a ++ opWarn t b
        | _ => []
      IO.println <| obj [("kind", q "bin"), ("op", q "?:"), ("a", q a.tok), ("b", q b.tok),
        ("impl", opResultJson r w), ("spec", answerJson (selAnswer a.ty b.ty))]
  -- 4. unary operators
  for a in Scalar.all do
    for op in [UnOp.neg, .bnot, .lnot] do
      let r := unResult op a
      let w := match r with | .ty _ ws => ws | _ => []
      IO.println <| obj [("kind", q "un"), ("op", q op.sym), ("a", q a.name),
        ("impl", opResultJson r w), ("spec", answerJson (unAnswer op a))]
  -- 5. composite conversions
  let shapes : List (String × Shape) :=
    [("s", .scalar), ("v3", .vec 3), ("v4", .vec 4), ("m22", .mat 2 2), ("m33", .mat 3 3)]
  for (fn, fs) in shapes do
    for (tn, ts) in shapes do
      if fs = .scalar ∧ ts = .scalar then continue
      for fr in Scalar.all do
        for to in Scalar.all do
          IO.println <| obj [("kind", q "comp"), ("fromShape", q fn), ("toShape", q tn),
            ("from", q fr.name), ("to", q to.name), ("impl", q (compositeVerdict ts to fs fr).toString)]

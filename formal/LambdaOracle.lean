/-
lambda-oracle: reads programs of the statement language in `Slang.Lambda.Model`, one per line
as `NAME <s-expression>`, and prints `NAME v1 v2 ...` (the values the program outputs, in
order) or `NAME ILL` when the model gives no result (out-of-range arithmetic, a write to a
capture, an error in the program text, or fuel exhausted).

Grammar (atoms are separated by spaces; a name is any atom):
  program := (prog (fns FN*) (globals (NAME EXPR)*) (body STMT*))
  FN      := (NAME (PARAM*) STMT*)
  STMT    := (decl x E) | (set x E) | (setidx x E E) | (gset x E) | (ret E)
           | (if E (STMT*) (STMT*)) | (for x LO HI (STMT*)) | (sw E ((K (STMT*))*) (STMT*))
           | (out E) | (exp E)
  E       := (lit n) | (true) | (false) | (var x) | (glob x) | (un op E) | (bin op E E)
           | (cond E E E) | (mk E*) | (idx E E) | (lam (x*) (STMT*)) | (fnref f)
           | (functor ((x E)*) (x*) (STMT*)) | (call E E*) | (callm x E*) | (map E E)
           | (map2 E E) | (gen n E) | (gen2 r c E) | (len E)
-/
import Slang.Lambda.Model

open Slang.Lambda

inductive SX where
  | atom : String → SX
  | list : List SX → SX
deriving Inhabited

partial def tokenize (s : String) : List String :=
  let s := (s.replace "(" " ( ").replace ")" " ) "
  (s.splitOn " ").filter (· ≠ "") |>.map id

partial def parseSX : List String → Option (SX × List String)
  | "(" :: rest =>
    let rec go (acc : Array SX) : List String → Option (SX × List String)
      | ")" :: r => some (.list acc.toList, r)
      | [] => none
      | ts => do
        let (x, r) ← parseSX ts
        go (acc.push x) r
    go #[] rest
  | ")" :: _ => none
  | a :: rest => some (.atom a, rest)
  | [] => none

def atomOf : SX → Option String
  | .atom a => some a
  | _ => none

def intOf (x : SX) : Option Int := do
  let a ← atomOf x
  if a.startsWith "-" then
    let n ← (a.drop 1).toNat?
    pure (-(n : Int))
  else
    let n ← a.toNat?
    pure n

partial def toExpr : SX → Option Expr
  | .list [.atom "lit", n] => (intOf n).map .lit
  | .list [.atom "true"] => some (.blit true)
  | .list [.atom "false"] => some (.blit false)
  | .list [.atom "var", x] => (atomOf x).map .var
  | .list [.atom "glob", x] => (atomOf x).map .glob
  | .list [.atom "un", op, e] => do pure (.un (← atomOf op) (← toExpr e))
  | .list [.atom "bin", op, a, b] => do pure (.bin (← atomOf op) (← toExpr a) (← toExpr b))
  | .list [.atom "cond", c, a, b] => do pure (.cond (← toExpr c) (← toExpr a) (← toExpr b))
  | .list (.atom "mk" :: es) => do pure (.mk (← es.mapM toExpr))
  | .list [.atom "idx", a, i] => do pure (.idx (← toExpr a) (← toExpr i))
  | .list [.atom "lam", .list ps, .list body] => do
    pure (.lam (← ps.mapM atomOf) (← body.mapM toStmt))
  | .list [.atom "fnref", f] => (atomOf f).map .fnref
  | .list [.atom "functor", .list fs, .list ps, .list body] => do
    let fs ← fs.mapM (fun f => match f with
      | .list [x, e] => do pure ((← atomOf x), (← toExpr e))
      | _ => none)
    pure (.functor fs (← ps.mapM atomOf) (← body.mapM toStmt))
  | .list (.atom "call" :: f :: args) => do pure (.call (← toExpr f) (← args.mapM toExpr))
  | .list (.atom "callm" :: x :: args) => do pure (.callm (← atomOf x) (← args.mapM toExpr))
  | .list [.atom "map", f, a] => do pure (.map (← toExpr f) (← toExpr a))
  | .list [.atom "map2", f, a] => do pure (.map2 (← toExpr f) (← toExpr a))
  | .list [.atom "gen", n, f] => do pure (.gen (← intOf n).toNat (← toExpr f))
  | .list [.atom "gen2", r, c, f] => do
    pure (.gen2 (← intOf r).toNat (← intOf c).toNat (← toExpr f))
  | .list [.atom "len", a] => do pure (.len (← toExpr a))
  | _ => none

where
  toStmt : SX → Option Stmt
  | .list [.atom "decl", x, e] => do pure (.decl (← atomOf x) (← toExpr e))
  | .list [.atom "set", x, e] => do pure (.set (← atomOf x) (← toExpr e))
  | .list [.atom "setidx", x, i, e] => do pure (.setIdx (← atomOf x) (← toExpr i) (← toExpr e))
  | .list [.atom "gset", x, e] => do pure (.gset (← atomOf x) (← toExpr e))
  | .list [.atom "ret", e] => do pure (.ret (← toExpr e))
  | .list [.atom "if", c, .list a, .list b] => do
    pure (.ite (← toExpr c) (← a.mapM toStmt) (← b.mapM toStmt))
  | .list [.atom "for", x, lo, hi, .list b] => do
    pure (.loop (← atomOf x) (← intOf lo) (← intOf hi) (← b.mapM toStmt))
  | .list [.atom "sw", e, .list cs, .list d] => do
    let cs ← cs.mapM (fun c => match c with
      | .list [k, .list b] => do pure ((← intOf k), (← b.mapM toStmt))
      | _ => none)
    pure (.sw (← toExpr e) cs (← d.mapM toStmt))
  | .list [.atom "out", e] => do pure (.out (← toExpr e))
  | .list [.atom "exp", e] => do pure (.exp (← toExpr e))
  | _ => none

def toFn : SX → Option (String × List String × List Stmt)
  | .list (n :: .list ps :: body) => do
    pure ((← atomOf n), (← ps.mapM atomOf), (← body.mapM toExpr.toStmt))
  | _ => none

def runProg (x : SX) : Option (List Int) := do
  match x with
  | .list [.atom "prog", .list (.atom "fns" :: fs), .list (.atom "globals" :: gs),
           .list (.atom "body" :: body)] =>
    let fns ← fs.mapM toFn
    let empty : St := { loc := [], ro := [], glo := [], out := [], fns := fns }
    let globals ← gs.mapM (fun g => match g with
      | .list [n, e] => do
        let e ← toExpr e
        let (v, _) ← eval .byValue 100 e empty
        pure ((← atomOf n), v)
      | _ => none)
    let body ← body.mapM toExpr.toStmt
    run .byValue 100000 fns globals body
  | _ => none

def main : IO Unit := do
  let stdin ← IO.getStdin
  let text ← stdin.readToEnd
  for line in text.splitOn "\n" do
    let line : String := String.ofList (line.toList.filter (fun c => c != '\r'))
    if line.length == 0 then continue
    let parts : List String := line.splitOn " "
    let name := List.headD parts ""
    let rest := " ".intercalate (List.tail parts)
    let res := match parseSX (tokenize rest) with
      | some (sx, []) => runProg sx
      | _ => none
    match res with
    | some vs => IO.println (name ++ " " ++ " ".intercalate (vs.map toString))
    | none => IO.println (name ++ " ILL")

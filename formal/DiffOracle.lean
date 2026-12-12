import Slang.Diff.Core

/-
diff-oracle: reads a flattened differentiable program and queries from a file (or stdin) and
prints the values the model in `Slang/Diff/Core.lean` gives: the primal result (`Fn.run`), the
forward-mode tangents (`Fn.fwdDiff`) for each unit input tangent, and the reverse-mode `.d`
values (`Fn.bwdDiff`) for each unit output derivative. It computes them through a memoized
evaluator that is proved equal to the model (`runM_eq`, `fwdDiffM_eq`, `bwdDiffM_eq` below).

Input (S-expressions, one program then any number of queries):

  (fn K N (DIR ...) (DIFF ...) (RETSLOT ...) (RETDIFF ...) BODY)
      N is the number of slots to tabulate (any value gives the same answers, see below); DIR is i, o or x (in, out, inout) for each parameter slot 0..K-1, DIFF is 0 or 1;
      RETSLOT lists the slots of the return value, RETDIFF gives 0 or 1 for each.
  (prim (X ...) (OUT ...))          print "P" and the final values of the OUT slots
  (jac (X ...) (OUT ...) (IN ...))  print "P ..." as above, then for each IN slot i a line
                                    "F i t..." (tangents of OUT for unit tangent on i), then for
                                    each OUT slot o a line "B o a..." (the `.d` written for the IN
                                    slots by bwd_diff with unit derivative on o)

Expressions: (c N) (v N) (+ a b) (- a b) (* a b) (neg a) (detach a) (sel BASE LEN ix)
             (cond c a b) (ecall F a b)
Statements:  (skip) (set X e) (setsel BASE LEN ix e) (seq s ...) (if c a b) (loop K c s)
             (call M BODY ((J e) ...) ((X J) ...))
-/
open Slang.Diff


/-! ## A memoized evaluator, proved equal to the model

The compiled code of `Stmt.exec`, `Stmt.fwd` and `Stmt.bwd` returns environments as closures,
and the Lean compiler eta-expands a function that returns a function: `exec (seq a b) ρ` then
re-runs `a` at every lookup, which is exponential in the length of the program. The oracle
therefore evaluates through `MEnv`, a table of the first `N` slots (the rest falls back to the
closure), materialized after every statement. `get_execM`, `get_fwdM`, `get_bwdM` prove that the
memoized evaluator computes exactly the model's functions, for every `N`. -/

structure MEnv where
  arr : Array Int
  rest : Env

def MEnv.get (m : MEnv) (i : Nat) : Int := if h : i < m.arr.size then m.arr[i] else m.rest i

def mat (N : Nat) (f : Env) : MEnv := ⟨Array.ofFn (n := N) fun j => f j, f⟩

theorem get_mat (N : Nat) (f : Env) : (mat N f).get = f := by
  funext i; unfold MEnv.get
  by_cases h : i < (mat N f).arr.size
  · simp only [h, dite_true]; simp [mat]
  · simp only [h, dite_false]; rfl

def execM (N : Nat) : Stmt → MEnv → MEnv
  | .seq a b, ρ => execM N b (execM N a ρ)
  | .ite c a b, ρ => if c.eval ρ.get > 0 then execM N a ρ else execM N b ρ
  | .call m body cin cout, ρ =>
      mat N (coutExec cout (execM m body (mat m (cinExec cin ρ.get vzero))).get ρ.get)
  | s, ρ => mat N (s.exec ρ.get)

theorem get_execM (s : Stmt) : ∀ N ρ, (execM N s ρ).get = s.exec ρ.get := by
  induction s with
  | seq a b iha ihb => intro N ρ; simp only [execM, Stmt.exec, ihb, iha]
  | ite c a b iha ihb => intro N ρ; simp only [execM, Stmt.exec]; split <;> simp [iha, ihb]
  | call m body cin cout ih => intro N ρ; simp only [execM, Stmt.exec, get_mat, ih]
  | _ => intro N ρ; simp only [execM, get_mat]

def fwdM (N : Nat) : Stmt → MEnv → MEnv → MEnv × MEnv
  | .seq a b, ρ, t => let p := fwdM N a ρ t; fwdM N b p.1 p.2
  | .ite c a b, ρ, t => if c.eval ρ.get > 0 then fwdM N a ρ t else fwdM N b ρ t
  | .call m body cin cout, ρ, t =>
      let p := fwdM m body (mat m (cinExec cin ρ.get vzero)) (mat m (cinTan cin ρ.get t.get vzero))
      (mat N (coutExec cout p.1.get ρ.get), mat N (coutExec cout p.2.get t.get))
  | s, ρ, t => let p := s.fwd ρ.get t.get; (mat N p.1, mat N p.2)

theorem get_fwdM (s : Stmt) : ∀ N ρ t,
    ((fwdM N s ρ t).1.get, (fwdM N s ρ t).2.get) = s.fwd ρ.get t.get := by
  induction s with
  | seq a b iha ihb =>
    intro N ρ t; simp only [fwdM, Stmt.fwd]
    rw [ihb, ← iha N ρ t]
  | ite c a b iha ihb => intro N ρ t; simp only [fwdM, Stmt.fwd]; split <;> simp [iha, ihb]
  | call m body cin cout ih =>
    intro N ρ t; simp only [fwdM, Stmt.fwd, get_mat]
    have := ih m (mat m (cinExec cin ρ.get vzero)) (mat m (cinTan cin ρ.get t.get vzero))
    simp only [get_mat] at this
    rw [← this]
  | _ => intro N ρ t; simp only [fwdM, get_mat]

def bwdM (N : Nat) : Stmt → MEnv → MEnv → MEnv
  | .seq a b, ρ, w => bwdM N a ρ (bwdM N b (execM N a ρ) w)
  | .ite c a b, ρ, w => if c.eval ρ.get > 0 then bwdM N a ρ w else bwdM N b ρ w
  | .call m body cin cout, ρ, w =>
      let q := coutBwd cout w.get
      let a0 := bwdM m body (mat m (cinExec cin ρ.get vzero)) (mat m q.2)
      mat N (vadd q.1 (cinBwd cin ρ.get a0.get).1)
  | s, ρ, w => mat N (s.bwd ρ.get w.get)

theorem get_bwdM (s : Stmt) : ∀ N ρ w, (bwdM N s ρ w).get = s.bwd ρ.get w.get := by
  induction s with
  | seq a b iha ihb => intro N ρ w; simp only [bwdM, Stmt.bwd, iha, ihb, get_execM]
  | ite c a b iha ihb => intro N ρ w; simp only [bwdM, Stmt.bwd]; split <;> simp [iha, ihb]
  | call m body cin cout ih => intro N ρ w; simp only [bwdM, Stmt.bwd, get_mat, ih]
  | _ => intro N ρ w; simp only [bwdM, get_mat]

/-- The oracle's `run`, `fwdDiff` and `bwdDiff`, through the memoized evaluator. -/
def runM (N : Nat) (f : Fn) (x : Env) : Env := (execM N f.body (mat N (f.entry x))).get

def fwdDiffM (N : Nat) (f : Fn) (x t : Env) : Env × Env :=
  let p := fwdM N f.body (mat N (f.entry x)) (mat N (f.entryTan t))
  (p.1.get, p.2.get)

def bwdDiffM (N : Nat) (f : Fn) (p d dRes : Env) : Env :=
  let w := (bwdM N f.body (mat N (f.entry p)) (mat N (f.seed d dRes))).get
  let w' := (mat N w).get
  fun i => if i < f.k ∧ f.dir i ≠ .out ∧ f.diff i = true then w' i else d i

theorem runM_eq (N : Nat) (f : Fn) (x : Env) : runM N f x = f.run x := by
  simp only [runM, Fn.run, get_execM, get_mat]

theorem fwdDiffM_eq (N : Nat) (f : Fn) (x t : Env) : fwdDiffM N f x t = f.fwdDiff x t := by
  simp only [fwdDiffM, Fn.fwdDiff]
  have := get_fwdM f.body N (mat N (f.entry x)) (mat N (f.entryTan t))
  simp only [get_mat] at this
  exact this

theorem bwdDiffM_eq (N : Nat) (f : Fn) (p d dRes : Env) :
    bwdDiffM N f p d dRes = f.bwdDiff p d dRes := by
  simp only [bwdDiffM, get_bwdM, get_mat]; rfl

inductive Sx where
  | atom : String → Sx
  | list : List Sx → Sx
  deriving Inhabited

partial def tokenize (s : String) : List String :=
  let rec go (cs : List Char) (cur : String) (acc : Array String) : Array String :=
    match cs with
    | [] => if cur.isEmpty then acc else acc.push cur
    | c :: rest =>
      if c == '(' || c == ')' then
        let acc := if cur.isEmpty then acc else acc.push cur
        go rest "" (acc.push (String.singleton c))
      else if c == ' ' || c == '\n' || c == '\t' || c == '\r' then
        go rest "" (if cur.isEmpty then acc else acc.push cur)
      else go rest (cur.push c) acc
  (go s.toList "" #[]).toList

partial def parseSx : List String → Except String (Sx × List String)
  | [] => .error "unexpected end of input"
  | "(" :: rest =>
    let rec items (ts : List String) (acc : Array Sx) : Except String (Sx × List String) :=
      match ts with
      | ")" :: r => .ok (.list acc.toList, r)
      | [] => .error "missing )"
      | _ => do
        let (x, r) ← parseSx ts
        items r (acc.push x)
    items rest #[]
  | ")" :: _ => .error "unexpected )"
  | a :: rest => .ok (.atom a, rest)

partial def parseAll (ts : List String) (acc : Array Sx) : Except String (Array Sx) :=
  match ts with
  | [] => .ok acc
  | _ => do
    let (x, r) ← parseSx ts
    parseAll r (acc.push x)

def toInt : Sx → Except String Int
  | .atom a => match a.toInt? with
    | some v => .ok v
    | none => .error s!"not an integer: {a}"
  | _ => .error "expected an integer"

def toNat' (x : Sx) : Except String Nat := do
  let v ← toInt x
  if v < 0 then .error "expected a natural number" else .ok v.toNat

partial def toExpr : Sx → Except String Expr
  | .list [.atom "c", n] => return .const (← toInt n)
  | .list [.atom "v", n] => return .var (← toNat' n)
  | .list [.atom "+", a, b] => return .add (← toExpr a) (← toExpr b)
  | .list [.atom "-", a, b] => return .sub (← toExpr a) (← toExpr b)
  | .list [.atom "*", a, b] => return .mul (← toExpr a) (← toExpr b)
  | .list [.atom "neg", a] => return .neg (← toExpr a)
  | .list [.atom "detach", a] => return .detach (← toExpr a)
  | .list [.atom "sel", b, l, ix] => return .sel (← toNat' b) (← toNat' l) (← toExpr ix)
  | .list [.atom "cond", c, a, b] => return .cond (← toExpr c) (← toExpr a) (← toExpr b)
  | .list [.atom "ecall", f, a, b] => return .call (← toExpr f) (← toExpr a) (← toExpr b)
  | _ => .error "bad expression"

partial def toStmt : Sx → Except String Stmt
  | .list [.atom "skip"] => return .skip
  | .list [.atom "set", x, e] => return .assign (← toNat' x) (← toExpr e)
  | .list [.atom "setsel", b, l, ix, e] =>
    return .assignSel (← toNat' b) (← toNat' l) (← toExpr ix) (← toExpr e)
  | .list (.atom "seq" :: ss) => do
    let xs ← ss.mapM toStmt
    return xs.foldr (fun s acc => match acc with
      | .skip => s
      | _ => .seq s acc) .skip
  | .list [.atom "if", c, a, b] => return .ite (← toExpr c) (← toStmt a) (← toStmt b)
  | .list [.atom "loop", k, c, s] => return .loop (← toNat' k) (← toExpr c) (← toStmt s)
  | .list [.atom "call", m, body, .list cin, .list cout] => do
    let cin' ← cin.mapM fun
      | .list [j, e] => do return ((← toNat' j), (← toExpr e))
      | _ => .error "bad copy-in"
    let cout' ← cout.mapM fun
      | .list [x, j] => do return ((← toNat' x), (← toNat' j))
      | _ => .error "bad copy-out"
    return .call (← toNat' m) (← toStmt body) cin' cout'
  | _ => .error "bad statement"

def listOf (f : Sx → Except String α) : Sx → Except String (List α)
  | .list xs => xs.mapM f
  | _ => .error "expected a list"

def toDir : Sx → Except String Dir
  | .atom "i" => .ok .inn
  | .atom "o" => .ok .out
  | .atom "x" => .ok .inout
  | _ => .error "bad direction"

def envOf (xs : List Int) : Env := fun i => xs.getD i 0

def retDiffOf (rets retd : List Nat) (i : Nat) : Bool :=
  match rets.idxOf? i with
  | some j => retd.getD j 0 == 1
  | none => false

def toFn : Sx → Except String (Nat × Fn)
  | .list [.atom "fn", k, n, dirs, diffs, rets, retd, body] => do
    let k ← toNat' k
    let n ← toNat' n
    let dirs ← listOf toDir dirs
    let diffs ← listOf toNat' diffs
    let rets ← listOf toNat' rets
    let retd ← listOf toNat' retd
    let body ← toStmt body
    let func : Fn := ⟨k, fun i => dirs.getD i .inn, fun i => diffs.getD i 0 == 1,
      fun i => rets.contains i, retDiffOf rets retd, body⟩
    return (n, func)
  | _ => .error "expected (fn ...)"

def showRow (xs : List Int) : String := " ".intercalate (xs.map toString)

def query (N : Nat) (f : Fn) : Sx → Except String (List String)
  | .list [.atom "prim", xs, outs] => do
    let x := envOf (← listOf toInt xs)
    let outs ← listOf toNat' outs
    let r := (mat N (runM N f x)).get
    return ["P " ++ showRow (outs.map r)]
  | .list [.atom "jac", xs, outs, ins] => do
    let x := envOf (← listOf toInt xs)
    let outs ← listOf toNat' outs
    let ins ← listOf toNat' ins
    let r := (mat N (runM N f x)).get
    let mut lines := ["P " ++ showRow (outs.map r)]
    for i in ins do
      let t := (mat N (fwdDiffM N f x (single i 1)).2).get
      lines := lines ++ [s!"F {i} " ++ showRow (outs.map t)]
    for o in outs do
      let (d, dRes) := if f.retSlot o then (vzero, single o 1) else (single o 1, vzero)
      let b := bwdDiffM N f x d dRes
      lines := lines ++ [s!"B {o} " ++ showRow (ins.map b)]
    return lines
  | _ => .error "bad query"

def main (args : List String) : IO UInt32 := do
  let src ← match args with
    | [p] => IO.FS.readFile p
    | _ => (← IO.getStdin).readToEnd
  match parseAll (tokenize src) #[] with
  | .error e => IO.eprintln s!"diff-oracle: parse error: {e}"; return 1
  | .ok xs =>
    if xs.size == 0 then
      IO.eprintln "diff-oracle: empty input"; return 1
    match toFn xs[0]! with
    | .error e => IO.eprintln s!"diff-oracle: {e}"; return 1
    | .ok (n, f) =>
      for q in xs.toList.drop 1 do
        match query n f q with
        | .error e => IO.eprintln s!"diff-oracle: {e}"; return 1
        | .ok ls => for l in ls do IO.println l
      return 0

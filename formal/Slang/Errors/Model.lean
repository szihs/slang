/-
A small model of Slang error handling (`throws`, `try`, `throw`, `do`/`catch`, `defer`),
`Optional` values and `if (let ...)`.

There are two meanings.

* The *direct* meaning (`D.evalE`, `D.execS`, `D.scope`, `D.runDs`) follows the language
  documents: a statement ends normally, with `break`, `continue`, `return v`, a thrown error,
  or stuck (a program the documents reject or leave undefined). A thrown error is matched
  against the handlers of the enclosing `do`/`catch` statements by its type, at run time.
  The flag `ac` ("after catch") selects when the deferred statements of scopes that a caught
  error leaves are run:
    `ac = true`  after the `catch` body (`statements-defer.md`: "the deferred statement is
                 executed after the `catch` body has been executed"),
    `ac = false` while the error leaves each scope, before the `catch` body (unwinding).

* The *lowered* meaning (`T.*`) follows the compiler. A function that throws returns a
  struct `Res` with fields `tag` (true for an error), `value` and `error`; the field that the
  tag does not select holds a default value (`slang-ir-lower-result-type.cpp`,
  `processMakeResultValue` / `processMakeResultError`). A `try` is a call followed by a test
  of the tag and either a branch to a handler that the lowering chose statically, or a
  `return` of a `Res` with the error (`emitCallToVal` with `TryClauseType::Standard` and
  `findErrorHandler` in `slang-lower-to-ir.cpp`, then `processTryCall` in
  `slang-ir-lower-error-handling.cpp`). A `throw` is a branch to the statically chosen handler
  or a `return` of an error result (`visitThrowStmt`, `processThrow`). A `return` in a throwing
  function returns a `Res` with tag false (`processReturn`). A `do`/`catch` is a labelled
  region whose handlers are entered by a branch that carries the error value
  (`visitCatchStmt`). Every exit of a scope runs the scope's deferred statements
  (`lowerDefer` copies them in front of every branch that leaves the scope).

`Sim.lean` proves that the lowered meaning of `lower p` equals the direct meaning of `p` with
`ac = false`, for every program and every amount of fuel.
-/

namespace Slang.Errors

inductive Val where
  | int (n : Int)
  | opt (o : Option Int)
deriving Repr, DecidableEq, Inhabited

/-- An error object: the id of its type and its payload. -/
structure Err where
  ty : Nat
  v : Int
deriving Repr, DecidableEq

inductive BinOp where
  | add | sub | mul | lt | eq
deriving Repr, DecidableEq

def BinOp.apply : BinOp → Int → Int → Int
  | .add, a, b => a + b
  | .sub, a, b => a - b
  | .mul, a, b => a * b
  | .lt, a, b => if a < b then 1 else 0
  | .eq, a, b => if a = b then 1 else 0

inductive Expr where
  | lit (n : Int)
  | var (x : Nat)
  | bin (op : BinOp) (a b : Expr)
  | land (a b : Expr)
  | lor (a b : Expr)
  | cond (c a b : Expr)
  /-- A call of a function that does not throw. -/
  | call (f : Nat) (a : Expr)
  /-- `try f(a)`. -/
  | tryCall (f : Nat) (a : Expr)
  | none
  | some (a : Expr)
  | hasValue (a : Expr)
  | value (a : Expr)
deriving Repr, Inhabited

mutual
inductive Stmt where
  | skip
  | seq (a b : Stmt)
  | assign (x : Nat) (e : Expr)
  | emit (e : Expr)
  | ite (c : Expr) (a b : Stmt)
  /-- `if (let x = e) a else b` -/
  | ifLet (x : Nat) (e : Expr) (a b : Stmt)
  | while (c : Expr) (body : Stmt)
  | brk
  | cont
  | ret (e : Expr)
  /-- `throw e;` where `e` has the error type `ty`. -/
  | throw (ty : Nat) (e : Expr)
  | block (s : Stmt)
  | defer (s : Stmt)
  | doCatch (body : Stmt) (hs : Handlers)
deriving Repr, Inhabited

/-- The `catch` clauses of one `do` statement, in source order. `ty = none` is a catch-all
clause; otherwise the clause binds the error value to variable `x`. -/
inductive Handlers where
  | nil
  | cons (ty : Option Nat) (x : Nat) (h : Stmt) (rest : Handlers)
deriving Repr, Inhabited
end

/-- A function takes one argument (variable 0). `throws = some ty` declares `throws ty`. -/
structure Fn where
  throws : Option Nat
  body : Stmt
deriving Repr, Inhabited

structure Prog where
  fns : List Fn
  main : Stmt
deriving Repr, Inhabited

abbrev Env := Nat → Val

def Env.set (env : Env) (x : Nat) (v : Val) : Env := fun y => if y = x then v else env y

def Env.empty : Env := fun _ => .int 0

/-- Whether a clause of type `t` catches an error of type `ty`: exact type equality, no
conversion (`statements-do-catch.md`), and a catch-all catches everything. -/
def clauseMatches : Option Nat → Nat → Bool
  | none, _ => true
  | some t, ty => t == ty

def Handlers.findIdx : Handlers → Nat → Option Nat
  | .nil, _ => none
  | .cons t _ _ rest, ty => if clauseMatches t ty then some 0 else (rest.findIdx ty).map (· + 1)

def Handlers.get : Handlers → Nat → Option (Option Nat × Nat × Stmt)
  | .nil, _ => none
  | .cons t x h _, 0 => some (t, x, h)
  | .cons _ _ _ rest, i + 1 => rest.get i

def Handlers.tys : Handlers → List (Option Nat)
  | .nil => []
  | .cons t _ _ rest => t :: rest.tys

def truthy (k : Int) : Bool := k != 0

/-! ## Direct meaning -/

namespace D

inductive EOut where
  | val (v : Val)
  | thrw (e : Err)
  | stuck
deriving Repr, Inhabited

inductive Out where
  | norm
  | brk
  | cont
  | ret (v : Val)
  /-- A thrown error, with the deferred statements still to run (only with `ac = true`). -/
  | thrw (e : Err) (pend : List Stmt)
  | stuck
deriving Repr, Inhabited

/-- Continue with the value of an expression. -/
def bindV (r : EOut × List Int) (k : Val → EOut × List Int) : EOut × List Int :=
  match r with
  | (.val v, t) => let r2 := k v; (r2.1, t ++ r2.2)
  | (.thrw e, t) => (.thrw e, t)
  | (.stuck, t) => (.stuck, t)

/-- Continue with the integer value of an expression; an `Optional` is stuck. -/
def bindI (r : EOut × List Int) (k : Int → EOut × List Int) : EOut × List Int :=
  bindV r fun v => match v with
    | .int n => k n
    | .opt _ => (.stuck, [])

/-- A statement whose first step evaluates an expression. -/
def stmtE (env : Env) (r : EOut × List Int) (k : Val → Out × Env × List Int × List Stmt) :
    Out × Env × List Int × List Stmt :=
  match r with
  | (.val v, t) => let r2 := k v; (r2.1, r2.2.1, t ++ r2.2.2.1, r2.2.2.2)
  | (.thrw e, t) => (.thrw e [], env, t, [])
  | (.stuck, t) => (.stuck, env, t, [])

def stmtI (env : Env) (r : EOut × List Int) (k : Int → Out × Env × List Int × List Stmt) :
    Out × Env × List Int × List Stmt :=
  stmtE env r fun v => match v with
    | .int n => k n
    | .opt _ => (.stuck, env, [], [])

section
variable (ac : Bool) (fns : List Fn)

mutual
def evalE : Nat → Env → Expr → EOut × List Int
  | 0, _, _ => (.stuck, [])
  | _ + 1, _, .lit k => (.val (.int k), [])
  | _ + 1, env, .var x => (.val (env x), [])
  | n + 1, env, .bin op a b =>
      bindI (evalE n env a) fun x => bindI (evalE n env b) fun y => (.val (.int (op.apply x y)), [])
  | n + 1, env, .land a b =>
      bindI (evalE n env a) fun x =>
        if truthy x then bindI (evalE n env b) fun y => (.val (.int (if truthy y then 1 else 0)), [])
        else (.val (.int 0), [])
  | n + 1, env, .lor a b =>
      bindI (evalE n env a) fun x =>
        if truthy x then (.val (.int 1), [])
        else bindI (evalE n env b) fun y => (.val (.int (if truthy y then 1 else 0)), [])
  | n + 1, env, .cond c a b =>
      bindI (evalE n env c) fun x => if truthy x then evalE n env a else evalE n env b
  | n + 1, env, .call f a =>
      bindV (evalE n env a) fun v =>
        match fns[f]? with
        | Option.none => (.stuck, [])
        | Option.some fn =>
          if fn.throws.isSome then (.stuck, []) else
          match scope n (Env.empty.set 0 v) fn.body with
          | (.ret r, _, t) => (.val r, t)
          | (.norm, _, t) => (.val (.int 0), t)
          | (_, _, t) => (.stuck, t)
  | n + 1, env, .tryCall f a =>
      bindV (evalE n env a) fun v =>
        match fns[f]? with
        | Option.none => (.stuck, [])
        | Option.some fn =>
          match fn.throws with
          | Option.none => (.stuck, [])
          | Option.some fty =>
            match scope n (Env.empty.set 0 v) fn.body with
            | (.ret r, _, t) => (.val r, t)
            | (.norm, _, t) => (.val (.int 0), t)
            | (.thrw e pend, env1, t) =>
              -- The pending deferred statements of the callee run before the error reaches
              -- the caller. The error object leaves with the declared error type of `f`.
              match runDs n env1 pend with
              | Option.some (_, t2) => (.thrw ⟨fty, e.v⟩, t ++ t2)
              | Option.none => (.stuck, t)
            | (_, _, t) => (.stuck, t)
  | _ + 1, _, .none => (.val (.opt Option.none), [])
  | n + 1, env, .some a => bindI (evalE n env a) fun x => (.val (.opt (Option.some x)), [])
  | n + 1, env, .hasValue a =>
      bindV (evalE n env a) fun v => match v with
        | .opt o => (.val (.int (if o.isSome then 1 else 0)), [])
        | .int _ => (.stuck, [])
  | n + 1, env, .value a =>
      bindV (evalE n env a) fun v => match v with
        | .opt (Option.some x) => (.val (.int x), [])
        | _ => (.stuck, [])

/-- Execute a statement at the current scope level. The last component is the list of
statements deferred at this level, in the order of their `defer` statements. -/
def execS : Nat → Env → Stmt → Out × Env × List Int × List Stmt
  | 0, env, _ => (.stuck, env, [], [])
  | _ + 1, env, .skip => (.norm, env, [], [])
  | n + 1, env, .seq a b =>
      match execS n env a with
      | (.norm, env1, t1, ds1) =>
        match execS n env1 b with
        | (o2, env2, t2, ds2) => (o2, env2, t1 ++ t2, ds1 ++ ds2)
      | r => r
  | n + 1, env, .assign x e => stmtE env (evalE n env e) fun v => (.norm, env.set x v, [], [])
  | n + 1, env, .emit e => stmtI env (evalE n env e) fun k => (.norm, env, [k], [])
  | n + 1, env, .ite c a b =>
      stmtI env (evalE n env c) fun k =>
        match scope n env (if truthy k then a else b) with
        | (o, env1, t) => (o, env1, t, [])
  | n + 1, env, .ifLet x e a b =>
      stmtE env (evalE n env e) fun v => match v with
        | .opt (Option.some k) =>
          match scope n (env.set x (.int k)) a with
          | (o, env1, t) => (o, env1, t, [])
        | .opt Option.none =>
          match scope n env b with
          | (o, env1, t) => (o, env1, t, [])
        | .int _ => (.stuck, env, [], [])
  | n + 1, env, .while c body =>
      stmtI env (evalE n env c) fun k =>
        if truthy k then
          match scope n env body with
          | (.norm, env1, t) | (.cont, env1, t) =>
            match execS n env1 (.while c body) with
            | (o2, env2, t2, _) => (o2, env2, t ++ t2, [])
          | (.brk, env1, t) => (.norm, env1, t, [])
          | (o, env1, t) => (o, env1, t, [])
        else (.norm, env, [], [])
  | _ + 1, env, .brk => (.brk, env, [], [])
  | _ + 1, env, .cont => (.cont, env, [], [])
  | n + 1, env, .ret e => stmtE env (evalE n env e) fun v => (.ret v, env, [], [])
  | n + 1, env, .throw ty e => stmtI env (evalE n env e) fun k => (.thrw ⟨ty, k⟩ [], env, [], [])
  | n + 1, env, .block s =>
      match scope n env s with
      | (o, env1, t) => (o, env1, t, [])
  | _ + 1, env, .defer s => (.norm, env, [], [s])
  | n + 1, env, .doCatch body hs =>
      match scope n env body with
      | (.thrw e pend, env1, t) =>
        match hs.findIdx e.ty with
        | Option.none => (.thrw e pend, env1, t, [])
        | Option.some i =>
          match hs.get i with
          | Option.none => (.stuck, env1, t, [])
          | Option.some (cty, x, h) =>
            let env2 := if cty.isSome then env1.set x (.int e.v) else env1
            match scope n env2 h with
            | (.thrw e2 pend2, env3, t2) => (.thrw e2 (pend2 ++ pend), env3, t ++ t2, [])
            | (.stuck, env3, t2) => (.stuck, env3, t ++ t2, [])
            | (o2, env3, t2) =>
              match runDs n env3 pend with
              | Option.some (env4, t3) => (o2, env4, t ++ t2 ++ t3, [])
              | Option.none => (.stuck, env3, t ++ t2, [])
      | (o, env1, t) => (o, env1, t, [])

/-- Execute a statement as a scope: run it, then its deferred statements in reverse order.
With `ac` an error leaves with the deferred statements still pending. -/
def scope : Nat → Env → Stmt → Out × Env × List Int
  | 0, env, _ => (.stuck, env, [])
  | n + 1, env, s =>
      match execS n env s with
      | (.stuck, env1, t, _) => (.stuck, env1, t)
      | (.thrw e pend, env1, t, ds) =>
        if ac then (.thrw e (pend ++ ds.reverse), env1, t)
        else
          -- Without `ac` nothing is ever pending (`pend` is always `[]`); we write `[]` so
          -- that this is visible from the definition.
          match runDs n env1 ds.reverse with
          | Option.some (env2, t2) => (.thrw e [], env2, t ++ t2)
          | Option.none => (.stuck, env1, t)
      | (o, env1, t, ds) =>
        match runDs n env1 ds.reverse with
        | Option.some (env2, t2) => (o, env2, t ++ t2)
        | Option.none => (.stuck, env1, t)

/-- Run deferred statements in list order. Each must end normally: a deferred statement
may not be left by `break`, `continue`, `return` or an uncaught error. -/
def runDs : Nat → Env → List Stmt → Option (Env × List Int)
  | _, env, [] => Option.some (env, [])
  | 0, _, _ :: _ => Option.none
  | n + 1, env, d :: ds =>
      match scope n env d with
      | (.norm, env1, t) =>
        match runDs n env1 ds with
        | Option.some (env2, t2) => Option.some (env2, t ++ t2)
        | Option.none => Option.none
      | _ => Option.none
end
end

/-- Run a program: `main` as a scope in an empty environment. -/
def run (ac : Bool) (p : Prog) (fuel : Nat) : Out × List Int :=
  match scope ac p.fns fuel Env.empty p.main with
  | (o, _, t) => (o, t)

end D

/-! ## Lowered meaning -/

namespace T

/-- Where a failing `try` goes: a handler (`label l i`: clause `i` of the `do`/`catch` with
label `l`) or back to the caller (`propagate`). -/
inductive Hd where
  | label (l i : Nat)
  | propagate
deriving Repr, DecidableEq

inductive TExpr where
  | lit (n : Int)
  | var (x : Nat)
  | bin (op : BinOp) (a b : TExpr)
  | land (a b : TExpr)
  | lor (a b : TExpr)
  | cond (c a b : TExpr)
  | call (f : Nat) (a : TExpr)
  /-- `r = f(a); if (r.tag) goto h(r.error); r.value` -/
  | tryR (f : Nat) (a : TExpr) (h : Hd)
  | none
  | some (a : TExpr)
  | hasValue (a : TExpr)
  | value (a : TExpr)
deriving Repr, Inhabited

mutual
inductive TStmt where
  | skip
  | seq (a b : TStmt)
  | assign (x : Nat) (e : TExpr)
  | emit (e : TExpr)
  | ite (c : TExpr) (a b : TStmt)
  | ifLet (x : Nat) (e : TExpr) (a b : TStmt)
  | while (c : TExpr) (body : TStmt)
  | brk
  | cont
  /-- `return e` in a function that does not throw -/
  | ret (e : TExpr)
  /-- `return makeResultValue(e)` -/
  | retOk (e : TExpr)
  /-- `return makeResultError(e)` -/
  | retErr (e : TExpr)
  /-- branch to clause `i` of the `catch` with label `l`, passing `e` -/
  | jmp (l i : Nat) (e : TExpr)
  | block (s : TStmt)
  | defer (s : TStmt)
  /-- the region of a `do`/`catch` with label `l` -/
  | catchL (l : Nat) (body : TStmt) (hs : THandlers)
deriving Repr, Inhabited

inductive THandlers where
  | nil
  | cons (bind : Option Nat) (h : TStmt) (rest : THandlers)
deriving Repr, Inhabited
end

def THandlers.get : THandlers → Nat → Option (Option Nat × TStmt)
  | .nil, _ => none
  | .cons b h _, 0 => some (b, h)
  | .cons _ _ rest, i + 1 => rest.get i

structure TFn where
  throws : Bool
  body : TStmt
deriving Repr, Inhabited

/-- The struct that a `Result<T, E>` becomes. -/
structure Res where
  tag : Bool
  value : Val
  error : Int
deriving Repr, DecidableEq

inductive TRet where
  | plain (v : Val)
  | res (r : Res)
deriving Repr, DecidableEq

inductive TEOut where
  | val (v : Val)
  | jmp (l i : Nat) (v : Int)
  | ret (r : TRet)
  | stuck
deriving Repr, DecidableEq

inductive TOut where
  | norm
  | brk
  | cont
  | ret (r : TRet)
  | jmp (l i : Nat) (v : Int)
  | stuck
deriving Repr, DecidableEq

/-- The default value of the value field of an error result. -/
def dflt : Val := .int 0

def escape (h : Hd) (v : Int) : TEOut :=
  match h with
  | .label l i => .jmp l i v
  | .propagate => .ret (.res ⟨true, dflt, v⟩)

def bindV (r : TEOut × List Int) (k : Val → TEOut × List Int) : TEOut × List Int :=
  match r with
  | (.val v, t) => let r2 := k v; (r2.1, t ++ r2.2)
  | (.jmp l i v, t) => (.jmp l i v, t)
  | (.ret r, t) => (.ret r, t)
  | (.stuck, t) => (.stuck, t)

def bindI (r : TEOut × List Int) (k : Int → TEOut × List Int) : TEOut × List Int :=
  bindV r fun v => match v with
    | .int n => k n
    | .opt _ => (.stuck, [])

def stmtE (env : Env) (r : TEOut × List Int) (k : Val → TOut × Env × List Int × List TStmt) :
    TOut × Env × List Int × List TStmt :=
  match r with
  | (.val v, t) => let r2 := k v; (r2.1, r2.2.1, t ++ r2.2.2.1, r2.2.2.2)
  | (.jmp l i v, t) => (.jmp l i v, env, t, [])
  | (.ret r, t) => (.ret r, env, t, [])
  | (.stuck, t) => (.stuck, env, t, [])

def stmtI (env : Env) (r : TEOut × List Int) (k : Int → TOut × Env × List Int × List TStmt) :
    TOut × Env × List Int × List TStmt :=
  stmtE env r fun v => match v with
    | .int n => k n
    | .opt _ => (.stuck, env, [], [])

section
variable (fns : List TFn)

mutual
def evalE : Nat → Env → TExpr → TEOut × List Int
  | 0, _, _ => (.stuck, [])
  | _ + 1, _, .lit k => (.val (.int k), [])
  | _ + 1, env, .var x => (.val (env x), [])
  | n + 1, env, .bin op a b =>
      bindI (evalE n env a) fun x => bindI (evalE n env b) fun y => (.val (.int (op.apply x y)), [])
  | n + 1, env, .land a b =>
      bindI (evalE n env a) fun x =>
        if truthy x then bindI (evalE n env b) fun y => (.val (.int (if truthy y then 1 else 0)), [])
        else (.val (.int 0), [])
  | n + 1, env, .lor a b =>
      bindI (evalE n env a) fun x =>
        if truthy x then (.val (.int 1), [])
        else bindI (evalE n env b) fun y => (.val (.int (if truthy y then 1 else 0)), [])
  | n + 1, env, .cond c a b =>
      bindI (evalE n env c) fun x => if truthy x then evalE n env a else evalE n env b
  | n + 1, env, .call f a =>
      bindV (evalE n env a) fun v =>
        match fns[f]? with
        | Option.none => (.stuck, [])
        | Option.some fn =>
          if fn.throws then (.stuck, []) else
          match scope n (Env.empty.set 0 v) fn.body with
          | (.ret (.plain r), _, t) => (.val r, t)
          | (.norm, _, t) => (.val (.int 0), t)
          | (_, _, t) => (.stuck, t)
  | n + 1, env, .tryR f a h =>
      bindV (evalE n env a) fun v =>
        match fns[f]? with
        | Option.none => (.stuck, [])
        | Option.some fn =>
          if !fn.throws then (.stuck, []) else
          match scope n (Env.empty.set 0 v) fn.body with
          | (.ret (.res r), _, t) => if r.tag then (escape h r.error, t) else (.val r.value, t)
          | (.norm, _, t) => (.val (.int 0), t)
          | (_, _, t) => (.stuck, t)
  | _ + 1, _, .none => (.val (.opt Option.none), [])
  | n + 1, env, .some a => bindI (evalE n env a) fun x => (.val (.opt (Option.some x)), [])
  | n + 1, env, .hasValue a =>
      bindV (evalE n env a) fun v => match v with
        | .opt o => (.val (.int (if o.isSome then 1 else 0)), [])
        | .int _ => (.stuck, [])
  | n + 1, env, .value a =>
      bindV (evalE n env a) fun v => match v with
        | .opt (Option.some x) => (.val (.int x), [])
        | _ => (.stuck, [])

def execS : Nat → Env → TStmt → TOut × Env × List Int × List TStmt
  | 0, env, _ => (.stuck, env, [], [])
  | _ + 1, env, .skip => (.norm, env, [], [])
  | n + 1, env, .seq a b =>
      match execS n env a with
      | (.norm, env1, t1, ds1) =>
        match execS n env1 b with
        | (o2, env2, t2, ds2) => (o2, env2, t1 ++ t2, ds1 ++ ds2)
      | r => r
  | n + 1, env, .assign x e => stmtE env (evalE n env e) fun v => (.norm, env.set x v, [], [])
  | n + 1, env, .emit e => stmtI env (evalE n env e) fun k => (.norm, env, [k], [])
  | n + 1, env, .ite c a b =>
      stmtI env (evalE n env c) fun k =>
        match scope n env (if truthy k then a else b) with
        | (o, env1, t) => (o, env1, t, [])
  | n + 1, env, .ifLet x e a b =>
      stmtE env (evalE n env e) fun v => match v with
        | .opt (Option.some k) =>
          match scope n (env.set x (.int k)) a with
          | (o, env1, t) => (o, env1, t, [])
        | .opt Option.none =>
          match scope n env b with
          | (o, env1, t) => (o, env1, t, [])
        | .int _ => (.stuck, env, [], [])
  | n + 1, env, .while c body =>
      stmtI env (evalE n env c) fun k =>
        if truthy k then
          match scope n env body with
          | (.norm, env1, t) | (.cont, env1, t) =>
            match execS n env1 (.while c body) with
            | (o2, env2, t2, _) => (o2, env2, t ++ t2, [])
          | (.brk, env1, t) => (.norm, env1, t, [])
          | (o, env1, t) => (o, env1, t, [])
        else (.norm, env, [], [])
  | _ + 1, env, .brk => (.brk, env, [], [])
  | _ + 1, env, .cont => (.cont, env, [], [])
  | n + 1, env, .ret e => stmtE env (evalE n env e) fun v => (.ret (.plain v), env, [], [])
  | n + 1, env, .retOk e =>
      stmtE env (evalE n env e) fun v => (.ret (.res ⟨false, v, 0⟩), env, [], [])
  | n + 1, env, .retErr e =>
      stmtI env (evalE n env e) fun k => (.ret (.res ⟨true, dflt, k⟩), env, [], [])
  | n + 1, env, .jmp l i e => stmtI env (evalE n env e) fun k => (.jmp l i k, env, [], [])
  | n + 1, env, .block s =>
      match scope n env s with
      | (o, env1, t) => (o, env1, t, [])
  | _ + 1, env, .defer s => (.norm, env, [], [s])
  | n + 1, env, .catchL l body hs =>
      match scope n env body with
      | (.jmp l' i v, env1, t) =>
        if l' = l then
          match hs.get i with
          | Option.none => (.stuck, env1, t, [])
          | Option.some (b, h) =>
            let env2 := match b with
              | Option.some x => env1.set x (.int v)
              | Option.none => env1
            match scope n env2 h with
            | (o2, env3, t2) => (o2, env3, t ++ t2, [])
        else (.jmp l' i v, env1, t, [])
      | (o, env1, t) => (o, env1, t, [])

def scope : Nat → Env → TStmt → TOut × Env × List Int
  | 0, env, _ => (.stuck, env, [])
  | n + 1, env, s =>
      match execS n env s with
      | (.stuck, env1, t, _) => (.stuck, env1, t)
      | (o, env1, t, ds) =>
        match runDs n env1 ds.reverse with
        | Option.some (env2, t2) => (o, env2, t ++ t2)
        | Option.none => (.stuck, env1, t)

def runDs : Nat → Env → List TStmt → Option (Env × List Int)
  | _, env, [] => Option.some (env, [])
  | 0, _, _ :: _ => Option.none
  | n + 1, env, d :: ds =>
      match scope n env d with
      | (.norm, env1, t) =>
        match runDs n env1 ds with
        | Option.some (env2, t2) => Option.some (env2, t ++ t2)
        | Option.none => Option.none
      | _ => Option.none
end
end

end T

/-! ## Lowering -/

open T in
/-- The static handler search of `findErrorHandler`: walk the enclosing `do`/`catch`
statements from the innermost out and take the first clause whose type is the error type
(or a catch-all). `ctx` lists the clause types of each enclosing `do`/`catch`, innermost
first; the label of an entry is the number of entries outside it. -/
def resolve : List (List (Option Nat)) → Nat → Option (Nat × Nat)
  | [], _ => none
  | hs :: rest, ty =>
    match List.findIdx? (fun t => clauseMatches t ty) hs with
    | some i => some (rest.length, i)
    | none => resolve rest ty

open T in
def hdOf (ctx : List (List (Option Nat))) (ty : Nat) : Hd :=
  match resolve ctx ty with
  | some (l, i) => .label l i
  | none => .propagate

open T in
/-- The handler of a `try` on `f`: chosen from the declared error type of `f`. -/
def tryHd (fns : List Fn) (ctx : List (List (Option Nat))) (f : Nat) : Hd :=
  match fns[f]? with
  | some ⟨some ty, _⟩ => hdOf ctx ty
  | _ => .propagate

section
variable (fns : List Fn)
open T

def lowerE (ctx : List (List (Option Nat))) : Expr → TExpr
  | .lit k => .lit k
  | .var x => .var x
  | .bin op a b => .bin op (lowerE ctx a) (lowerE ctx b)
  | .land a b => .land (lowerE ctx a) (lowerE ctx b)
  | .lor a b => .lor (lowerE ctx a) (lowerE ctx b)
  | .cond c a b => .cond (lowerE ctx c) (lowerE ctx a) (lowerE ctx b)
  | .call f a => .call f (lowerE ctx a)
  | .tryCall f a => .tryR f (lowerE ctx a) (tryHd fns ctx f)
  | .none => .none
  | .some a => .some (lowerE ctx a)
  | .hasValue a => .hasValue (lowerE ctx a)
  | .value a => .value (lowerE ctx a)

mutual
def lowerS (ctx : List (List (Option Nat))) (thr : Bool) : Stmt → TStmt
  | .skip => .skip
  | .seq a b => .seq (lowerS ctx thr a) (lowerS ctx thr b)
  | .assign x e => .assign x (lowerE fns ctx e)
  | .emit e => .emit (lowerE fns ctx e)
  | .ite c a b => .ite (lowerE fns ctx c) (lowerS ctx thr a) (lowerS ctx thr b)
  | .ifLet x e a b => .ifLet x (lowerE fns ctx e) (lowerS ctx thr a) (lowerS ctx thr b)
  | .while c body => .while (lowerE fns ctx c) (lowerS ctx thr body)
  | .brk => .brk
  | .cont => .cont
  | .ret e => if thr then .retOk (lowerE fns ctx e) else .ret (lowerE fns ctx e)
  | .throw ty e =>
    match resolve ctx ty with
    | some (l, i) => .jmp l i (lowerE fns ctx e)
    | none => .retErr (lowerE fns ctx e)
  | .block s => .block (lowerS ctx thr s)
  | .defer s => .defer (lowerS ctx thr s)
  | .doCatch body hs =>
    -- The body sees this statement's clauses; the clause bodies see only the outer ones.
    .catchL ctx.length (lowerS (hs.tys :: ctx) thr body) (lowerHs ctx thr hs)

def lowerHs (ctx : List (List (Option Nat))) (thr : Bool) : Handlers → THandlers
  | .nil => .nil
  | .cons t x h rest =>
    .cons (t.map fun _ => x) (lowerS ctx thr h) (lowerHs ctx thr rest)
end
end

def lowerFn (fns : List Fn) (f : Fn) : T.TFn :=
  { throws := f.throws.isSome, body := lowerS fns [] f.throws.isSome f.body }

def lowerProg (p : Prog) : List T.TFn × T.TStmt :=
  (p.fns.map (lowerFn p.fns), lowerS p.fns [] false p.main)

def T.run (p : List T.TFn × T.TStmt) (fuel : Nat) : T.TOut × List Int :=
  match T.scope p.1 fuel Env.empty p.2 with
  | (o, _, t) => (o, t)

/-! ## How a direct outcome looks after lowering -/

open T in
def escErr (ctx : List (List (Option Nat))) (e : Err) : TEOut := escape (hdOf ctx e.ty) e.v

open T in
def encE (ctx : List (List (Option Nat))) : D.EOut → TEOut
  | .val v => .val v
  | .thrw e => escErr ctx e
  | .stuck => .stuck

open T in
def encO (ctx : List (List (Option Nat))) (thr : Bool) : D.Out → TOut
  | .norm => .norm
  | .brk => .brk
  | .cont => .cont
  | .ret v => .ret (if thr then .res ⟨false, v, 0⟩ else .plain v)
  | .thrw e _ =>
    match hdOf ctx e.ty with
    | .label l i => .jmp l i e.v
    | .propagate => .ret (.res ⟨true, dflt, e.v⟩)
  | .stuck => .stuck

end Slang.Errors

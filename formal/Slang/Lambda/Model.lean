/-
Lambdas, function objects and the `slang.functional` module.

Sources:
* User guide, docs/user-guide/03-convenience-features.md, section "Lambda Expressions
  (Experimental)" (from :1199 "Slang supports lambda expressions" to the end of the section):
  a lambda is `(params) => expr` or `(params) => { ...; return e; }`; it implements
  `IFunc<R, Args...>`; it may capture variables of the enclosing scope; "Captured variables
  are read-only inside the lambda body"; only non-capturing lambdas coerce to `functype`.
  The guide does not say whether a capture copies the value or refers to the variable.
* Spec clone, specification/expressions-lambda.md: the chapter is the single word "TODO".
  specification/generics.md:476-500 shows a named struct `Adder : IFunc<int, int, int>` with
  `operator()`.
* source/standard-modules/functional/functional.slang (commit 986e2f3d82): the public API is
  - `Array<T,N>.map<U>(f)` (two overloads: `F : IFunc<U,T>` and `functype(T) -> U`),
  - `Array<T,N>.generate(f)` with `F : IFunc<T,int>`, and the constructor `Array<T,N>(f)`,
  - the same three for `vector<T,N>`,
  - `matrix<T,R,C,L>.map(f)` (both overloads), `.generate(f)` with `F : IFunc<T,int,int>`,
    and the constructor `matrix<T,R,C,L>(f)`.
  Doc comments: map "Applies `function` to every element and returns the results in an array
  of the same length"; generate "evaluating `elementAt` once for every element index"; matrix
  map "preserves the matrix dimensions and layout"; matrix generate "once for every row and
  column index pair". An internal (non-doc) comment at :65 says "Each instruction calls
  `call` once per element, in index order"; the vector and matrix versions are loops in index
  order, the matrix loop has the row index outside.

Model.
* The functional operations are functions on `List` (array, vector) and `List (List _)`
  (matrix as a list of rows): `arrMap`, `arrGenerate`, `matMap`, `matGenerate`.
* A callee with side effects is a function `σ → α → σ × β` of a state; `mapST` and
  `generateST` call it once per element in index order and thread the state.
* A small statement language (`Expr`, `Stmt`) with closures, used by the executable oracle
  `lambda-oracle` and by the capture theorem. A lambda evaluates to a closure that holds a copy
  of the caller's local variables at the moment of evaluation (`Mode.byValue`). The
  alternative reading, in which the lambda body sees the caller's variables as they are when
  the closure is called, is `Mode.byRef`; it exists only to state the separating theorem.
* Integers are mathematical; every arithmetic result is checked against the 32-bit signed
  range and an out-of-range result makes the program ill-formed (evaluation returns `none`),
  so the generator never relies on overflow. Float-typed values in generated programs are
  always integers of small magnitude and use `+ - *` only, so they are modelled as `Int`
  (exact in binary32 below 2^24).
-/

namespace Slang.Lambda

/-! ## The functional module on lists -/

/-- `Array<T,N>.map(f)` and `vector<T,N>.map(f)`. -/
def arrMap {α β : Type} (f : α → β) (a : List α) : List β := a.map f

/-- `Array<T,N>.generate(f)`, `vector<T,N>.generate(f)` and the constructors `T[N](f)`. -/
def arrGenerate {α : Type} (n : Nat) (f : Nat → α) : List α :=
  List.ofFn (fun i : Fin n => f i.val)

/-- `matrix<T,R,C,L>.map(f)`: a matrix is its list of rows (row `r` is `m[r]`). -/
def matMap {α β : Type} (f : α → β) (m : List (List α)) : List (List β) :=
  m.map (fun row => row.map f)

/-- `matrix<T,R,C,L>.generate(f)`: element `[r][c]` is `f r c`. -/
def matGenerate {α : Type} (r c : Nat) (f : Nat → Nat → α) : List (List α) :=
  List.ofFn (fun i : Fin r => List.ofFn (fun j : Fin c => f i.val j.val))

/-- A callee with side effects, called once per element in index order. -/
def mapST {σ α β : Type} (f : σ → α → σ × β) : σ → List α → σ × List β
  | s, [] => (s, [])
  | s, x :: xs =>
    let p := f s x
    let q := mapST f p.1 xs
    (q.1, p.2 :: q.2)

/-- `generate` with a callee that has side effects: the indices `0 .. n-1` in order. -/
def generateST {σ α : Type} (f : σ → Nat → σ × α) (n : Nat) (s : σ) : σ × List α :=
  mapST f s (List.range n)

/-- The order in which a matrix operation visits `(row, column)`: row index outside,
as in the loops of functional.slang:134-139 and :164-169. -/
def matOrder (r c : Nat) : List (Nat × Nat) :=
  (List.range r).flatMap (fun i => (List.range c).map (fun j => (i, j)))

/-! ## A statement language with closures -/

mutual
/-- Expressions. Arrays, vectors, structs (fields by position) and matrices (rows) are all
`mk`; `map`/`gen`/`gen2`/`map2` are the functional module. -/
inductive Expr where
  | lit : Int → Expr
  | blit : Bool → Expr
  | var : String → Expr
  | glob : String → Expr
  | un : String → Expr → Expr
  | bin : String → Expr → Expr → Expr
  | cond : Expr → Expr → Expr → Expr
  | mk : List Expr → Expr
  | idx : Expr → Expr → Expr
  | lam : List String → List Stmt → Expr
  | fnref : String → Expr
  | functor : List (String × Expr) → List String → List Stmt → Expr
  | call : Expr → List Expr → Expr
  | callm : String → List Expr → Expr
  | map : Expr → Expr → Expr
  | map2 : Expr → Expr → Expr
  | gen : Nat → Expr → Expr
  | gen2 : Nat → Nat → Expr → Expr
  | len : Expr → Expr

/-- Statements. `loop x lo hi body` is `for (int x = lo; x < hi; x++) body`; `sw` is a
`switch` whose cases all end in `break`. -/
inductive Stmt where
  | decl : String → Expr → Stmt
  | set : String → Expr → Stmt
  | setIdx : String → Expr → Expr → Stmt
  | gset : String → Expr → Stmt
  | ret : Expr → Stmt
  | ite : Expr → List Stmt → List Stmt → Stmt
  | loop : String → Int → Int → List Stmt → Stmt
  | sw : Expr → List (Int × List Stmt) → List Stmt → Stmt
  | out : Expr → Stmt
  | exp : Expr → Stmt
end

/-- Values. `clo ps body env` is a lambda or a function object: parameters, body, and the
captured variables (for a function object, its fields). `fn` is a named function. -/
inductive Val where
  | int : Int → Val
  | bool : Bool → Val
  | arr : List Val → Val
  | clo : List String → List Stmt → List (String × Val) → Val
  | fn : String → Val

/-- How a lambda sees the variables of the enclosing scope. -/
inductive Mode where
  | byValue
  | byRef
deriving DecidableEq

/-- An environment: the innermost binding of a name comes first. -/
abbrev Env := List (String × Val)

def lookup (x : String) : Env → Option Val
  | [] => none
  | (y, v) :: r => if x = y then some v else lookup x r

/-- Replace the innermost binding of `x`; `none` if there is none. -/
def update (x : String) (v : Val) : Env → Option Env
  | [] => none
  | (y, w) :: r => if x = y then some ((y, v) :: r) else (update x v r).map ((y, w) :: ·)

/-- The machine state: locals of the running function, the names that are captures (read
only), globals, the output list, and named functions. -/
structure St where
  loc : Env
  ro : List String
  glo : Env
  out : List Int
  fns : List (String × List String × List Stmt)

def inRange (n : Int) : Bool := decide (-2147483648 ≤ n ∧ n ≤ 2147483647)

def chk (n : Int) : Option Val := if inRange n then some (.int n) else none

def binop (op : String) (a b : Val) : Option Val :=
  match a, b with
  | .int x, .int y =>
    if op = "+" then chk (x + y)
    else if op = "-" then chk (x - y)
    else if op = "*" then chk (x * y)
    else if op = "min" then chk (min x y)
    else if op = "max" then chk (max x y)
    else if op = "<" then some (.bool (decide (x < y)))
    else if op = "<=" then some (.bool (decide (x ≤ y)))
    else if op = "==" then some (.bool (decide (x = y)))
    else if op = "!=" then some (.bool (decide (x ≠ y)))
    else none
  | .bool x, .bool y =>
    if op = "==" then some (.bool (x == y))
    else if op = "!=" then some (.bool (x != y))
    else none
  | _, _ => none

def unop (op : String) (a : Val) : Option Val :=
  match op, a with
  | "neg", .int x => chk (-x)
  | "not", .bool b => some (.bool (!b))
  | "b2i", .bool b => some (.int (if b then 1 else 0))
  | "i2b", .int x => some (.bool (x ≠ 0))
  | "id", v => some v
  | _, _ => none

/-- Outcome of a statement list: fell through, or returned a value. -/
inductive Res where
  | normal : St → Res
  | ret : Val → St → Res

/-- Bind parameters to arguments (first parameter innermost is irrelevant: names differ). -/
def bindParams : List String → List Val → Option Env
  | [], [] => some []
  | p :: ps, v :: vs => (bindParams ps vs).map ((p, v) :: ·)
  | _, _ => none

/-- Leave a block: drop the locals it declared (assignments to outer locals are kept). -/
def popScope (n : Nat) (_outer : Env) : Res → Res
  | .normal s => .normal { s with loc := s.loc.drop (s.loc.length - n) }
  | .ret v s => .ret v s

mutual
/-- Evaluate an expression with fuel. -/
def eval (m : Mode) : Nat → Expr → St → Option (Val × St)
  | 0, _, _ => none
  | _ + 1, .lit n, s => (chk n).map (·, s)
  | _ + 1, .blit b, s => some (.bool b, s)
  | _ + 1, .var x, s => (lookup x s.loc).map (·, s)
  | _ + 1, .glob x, s => (lookup x s.glo).map (·, s)
  | k + 1, .un op e, s => do
    let (v, s) ← eval m k e s
    let r ← unop op v
    pure (r, s)
  | k + 1, .bin op a b, s => do
    let (va, s) ← eval m k a s
    if op = "&&" then
      match va with
      | .bool false => pure (.bool false, s)
      | .bool true => eval m k b s
      | _ => none
    else if op = "||" then
      match va with
      | .bool true => pure (.bool true, s)
      | .bool false => eval m k b s
      | _ => none
    else
      let (vb, s) ← eval m k b s
      let r ← binop op va vb
      pure (r, s)
  | k + 1, .cond c a b, s => do
    let (vc, s) ← eval m k c s
    match vc with
    | .bool true => eval m k a s
    | .bool false => eval m k b s
    | _ => none
  | k + 1, .mk es, s => do
    let (vs, s) ← evalList m k es s
    pure (.arr vs, s)
  | k + 1, .idx a i, s => do
    let (va, s) ← eval m k a s
    let (vi, s) ← eval m k i s
    match va, vi with
    | .arr vs, .int n => if 0 ≤ n then (vs[n.toNat]?).map (·, s) else none
    | _, _ => none
  | _ + 1, .lam ps body, s =>
    match m with
    | .byValue => some (.clo ps body s.loc, s)
    | .byRef => some (.clo ps body [], s)
  | _ + 1, .fnref f, s => some (.fn f, s)
  | k + 1, .functor fs ps body, s => do
    let (env, s) ← evalFields m k fs s
    pure (.clo ps body env, s)
  | k + 1, .call f args, s => do
    let (vf, s) ← eval m k f s
    let (va, s) ← evalList m k args s
    let (r, s, _) ← apply m k false vf va s
    pure (r, s)
  | k + 1, .callm x args, s => do
    let vf ← lookup x s.loc
    let (va, s) ← evalList m k args s
    let (r, s, vf') ← apply m k true vf va s
    let loc ← update x vf' s.loc
    pure (r, { s with loc := loc })
  | k + 1, .map f a, s => do
    let (vf, s) ← eval m k f s
    let (va, s) ← eval m k a s
    match va with
    | .arr xs => do
      let (ys, s) ← mapVals m k vf xs s
      pure (.arr ys, s)
    | _ => none
  | k + 1, .map2 f a, s => do
    let (vf, s) ← eval m k f s
    let (va, s) ← eval m k a s
    match va with
    | .arr rows => do
      let (ys, s) ← mapRows m k vf rows s
      pure (.arr ys, s)
    | _ => none
  | k + 1, .gen n f, s => do
    let (vf, s) ← eval m k f s
    let (ys, s) ← genVals m k vf 0 n s
    pure (.arr ys, s)
  | k + 1, .gen2 r c f, s => do
    let (vf, s) ← eval m k f s
    let (ys, s) ← genRows m k vf 0 r c s
    pure (.arr ys, s)
  | k + 1, .len a, s => do
    let (va, s) ← eval m k a s
    match va with
    | .arr xs => pure (.int xs.length, s)
    | _ => none

def evalList (m : Mode) : Nat → List Expr → St → Option (List Val × St)
  | 0, _, _ => none
  | _ + 1, [], s => some ([], s)
  | k + 1, e :: es, s => do
    let (v, s) ← eval m k e s
    let (vs, s) ← evalList m k es s
    pure (v :: vs, s)

def evalFields (m : Mode) : Nat → List (String × Expr) → St → Option (Env × St)
  | 0, _, _ => none
  | _ + 1, [], s => some ([], s)
  | k + 1, (x, e) :: es, s => do
    let (v, s) ← eval m k e s
    let (vs, s) ← evalFields m k es s
    pure ((x, v) :: vs, s)

/-- Call a function value. Returns the result, the caller's state (locals restored, globals
and output kept) and the function value after the call. `isMut` is true for a call of an
`IMutatingFunc` function object through an `inout` variable (`callm`): its fields are writable
and the updated fields come back in the returned function value; otherwise the captured
variables are read-only. -/
def apply (m : Mode) : Nat → Bool → Val → List Val → St → Option (Val × St × Val)
  | 0, _, _, _, _ => none
  | k + 1, isMut, .clo ps body env, args, s => do
    let pe ← bindParams ps args
    let (loc, ro) := match m with
      | .byValue => (pe ++ env, if isMut then [] else env.map (·.1))
      | .byRef => (pe ++ env ++ s.loc, (env ++ s.loc).map (·.1))
    let inner : St := { s with loc := loc, ro := ro }
    match execList m k body inner with
    | some (.ret v s') =>
      pure (v, { s' with loc := s.loc, ro := s.ro },
        .clo ps body (env.map (fun (x, v0) => (x, (lookup x s'.loc).getD v0))))
    | _ => none
  | k + 1, _, .fn f, args, s => do
    let (_, ps, body) ← s.fns.find? (fun d => d.1 = f)
    let pe ← bindParams ps args
    let inner : St := { s with loc := pe, ro := [] }
    match execList m k body inner with
    | some (.ret v s') => pure (v, { s' with loc := s.loc, ro := s.ro }, .fn f)
    | _ => none
  | _ + 1, _, _, _, _ => none

def mapVals (m : Mode) : Nat → Val → List Val → St → Option (List Val × St)
  | 0, _, _, _ => none
  | _ + 1, _, [], s => some ([], s)
  | k + 1, f, x :: xs, s => do
    let (y, s, _) ← apply m k false f [x] s
    let (ys, s) ← mapVals m k f xs s
    pure (y :: ys, s)

def mapRows (m : Mode) : Nat → Val → List Val → St → Option (List Val × St)
  | 0, _, _, _ => none
  | _ + 1, _, [], s => some ([], s)
  | k + 1, f, .arr row :: rows, s => do
    let (y, s) ← mapVals m k f row s
    let (ys, s) ← mapRows m k f rows s
    pure (.arr y :: ys, s)
  | _ + 1, _, _, _ => none

def genVals (m : Mode) : Nat → Val → Nat → Nat → St → Option (List Val × St)
  | 0, _, _, _, _ => none
  | _ + 1, _, _, 0, s => some ([], s)
  | k + 1, f, i, n + 1, s => do
    let (y, s, _) ← apply m k false f [.int i] s
    let (ys, s) ← genVals m k f (i + 1) n s
    pure (y :: ys, s)

def genRow (m : Mode) : Nat → Val → Nat → Nat → Nat → St → Option (List Val × St)
  | 0, _, _, _, _, _ => none
  | _ + 1, _, _, _, 0, s => some ([], s)
  | k + 1, f, r, j, n + 1, s => do
    let (y, s, _) ← apply m k false f [.int r, .int j] s
    let (ys, s) ← genRow m k f r (j + 1) n s
    pure (y :: ys, s)

def genRows (m : Mode) : Nat → Val → Nat → Nat → Nat → St → Option (List Val × St)
  | 0, _, _, _, _, _ => none
  | _ + 1, _, _, 0, _, s => some ([], s)
  | k + 1, f, i, n + 1, c, s => do
    let (row, s) ← genRow m k f i 0 c s
    let (rows, s) ← genRows m k f (i + 1) n c s
    pure (.arr row :: rows, s)

/-- Execute a statement list. -/
def execList (m : Mode) : Nat → List Stmt → St → Option Res
  | 0, _, _ => none
  | _ + 1, [], s => some (.normal s)
  | k + 1, st :: rest, s => do
    match ← exec m k st s with
    | .normal s => execList m k rest s
    | .ret v s => pure (.ret v s)

def exec (m : Mode) : Nat → Stmt → St → Option Res
  | 0, _, _ => none
  | k + 1, .decl x e, s => do
    let (v, s) ← eval m k e s
    pure (.normal { s with loc := (x, v) :: s.loc })
  | k + 1, .set x e, s => do
    if x ∈ s.ro then none else
    let (v, s) ← eval m k e s
    let loc ← update x v s.loc
    pure (.normal { s with loc := loc })
  | k + 1, .setIdx x i e, s => do
    if x ∈ s.ro then none else
    let (vi, s) ← eval m k i s
    let (v, s) ← eval m k e s
    match lookup x s.loc, vi with
    | some (.arr vs), .int n =>
      if 0 ≤ n ∧ n.toNat < vs.length then do
        let loc ← update x (.arr (vs.set n.toNat v)) s.loc
        pure (.normal { s with loc := loc })
      else none
    | _, _ => none
  | k + 1, .gset x e, s => do
    let (v, s) ← eval m k e s
    let glo ← update x v s.glo
    pure (.normal { s with glo := glo })
  | k + 1, .ret e, s => do
    let (v, s) ← eval m k e s
    pure (.ret v s)
  | k + 1, .ite c a b, s => do
    let (vc, s) ← eval m k c s
    let n := s.loc.length
    let r ← match vc with
      | .bool true => execList m k a s
      | .bool false => execList m k b s
      | _ => none
    pure (popScope n s.loc r)
  | k + 1, .loop x lo hi body, s =>
    let n := s.loc.length
    match runLoop m k x lo hi body { s with loc := (x, .int lo) :: s.loc } with
    | some r => some (popScope n s.loc r)
    | none => none
  | k + 1, .sw e cases dflt, s => do
    let (v, s) ← eval m k e s
    let n := s.loc.length
    match v with
    | .int x =>
      let body := match cases.find? (fun c => c.1 = x) with
        | some c => c.2
        | none => dflt
      let r ← execList m k body s
      pure (popScope n s.loc r)
    | _ => none
  | k + 1, .out e, s => do
    let (v, s) ← eval m k e s
    match v with
    | .int x => pure (.normal { s with out := s.out ++ [x] })
    | .bool b => pure (.normal { s with out := s.out ++ [if b then 1 else 0] })
    | _ => none
  | k + 1, .exp e, s => do
    let (_, s) ← eval m k e s
    pure (.normal s)

/-- The body of a counted loop; the loop variable is the innermost binding of `x`. -/
def runLoop (m : Mode) : Nat → String → Int → Int → List Stmt → St → Option Res
  | 0, _, _, _, _, _ => none
  | k + 1, x, i, hi, body, s =>
    if hi ≤ i then some (.normal s) else
    let n := s.loc.length
    match execList m k body s with
    | some (.ret v s') => some (.ret v s')
    | some (.normal s') =>
      -- drop the body's own declarations, then step the loop variable
      let loc := s'.loc.drop (s'.loc.length - n)
      match update x (.int (i + 1)) loc with
      | some loc' => runLoop m k x (i + 1) hi body { s' with loc := loc' }
      | none => none
    | none => none

end

/-- Run a whole program: globals, named functions, the body of `main`. -/
def run (m : Mode) (fuel : Nat) (fns : List (String × List String × List Stmt))
    (globals : Env) (body : List Stmt) : Option (List Int) :=
  match execList m fuel body { loc := [], ro := [], glo := globals, out := [], fns := fns } with
  | some (.normal s) => some s.out
  | _ => none

end Slang.Lambda

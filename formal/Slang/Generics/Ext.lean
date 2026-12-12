/-
An extension of the calculus of `Slang.Generics.Core` with the features the first model
left out:

* **interface inheritance** (`supers`, `interface I : J`), at any depth, including
  diamonds;
* **associated types with a constraint** (`assocs`, `associatedtype A : J`; `atys`,
  `typealias A = C` in a conforming type) and calls on them (`.assoc`, `T.A.m(..)`);
* **`where` clauses**: a generic function has a list of constraints on its one type
  parameter (`int f<T>(..) where T : I where T : J`);
* **conformance supplied by an extension**: a plain `extension S : I { .. }` adds to
  `confs` and `mems`; a generic `extension<T : J> T : I { .. }` adds its members to
  `gexts` (keyed by `J`) and, for every type that conforms to `J`, the pair `(c, I)` to
  `confs`.  A generic-extension member may now have the name of a requirement, in which case
  it fills the witness-table entry when the type provides no member of that name (what
  the compiler does);
* **static members**: receivers carry no data in either calculus, so `T.sm(x)` and
  `t.m(x)` are the same expression (`.self`); a `static const` requirement is a method that
  ignores its argument.
* **generic interfaces** are covered by instantiation: `I<int>` and `I<float>` are
  distinct interface numbers, and a requirement `m(T)` of `I<T>` is a distinct member name
  per instance (overloads differ by signature).  The calculus has no type arguments of its
  own.

The relation `confs` is the full conformance relation (the checker's result), not only
the declared one; `WF.confSup` says it is closed under inheritance.  `supers` likewise lists
the transitive inheritance relation; `WF.supTrans` says it is transitive.

As in `Core`, `evalS` is specialization by substitution with the source-level member rule,
and `evalD` is dictionary passing: a body under a constraint list `is` resolves a call on
its type parameter through the witness table of the interface that owns the requirement
(`reqOwner`), else through a generic extension on an interface it can see (`sees`).
-/
namespace Slang.Generics.Ext

inductive Expr where
  | lit (k : Int)
  | arg
  | add (a b : Expr)
  | mul (a b : Expr)
  | self (m : Nat) (a : Expr)              -- `t.m(a)` / `T.m(a)` on the current receiver type
  | on (c : Nat) (m : Nat) (a : Expr)      -- `C.m(a)` on concrete type `c`
  | assoc (t : Nat) (m : Nat) (a : Expr)   -- `T.A_t.m(a)`: on associated type `t` of the receiver
  | gen (f : Nat) (a : Expr)               -- `f<T>(a)` with `T` = the current receiver type
  | genAt (f : Nat) (c : Nat) (a : Expr)   -- `f<C>(a)`
  deriving Repr, DecidableEq, Inhabited

structure Program where
  /-- `(i, j)`: interface `i` inherits `j` (transitively). -/
  supers : List (Nat × Nat) := []
  /-- `(i, m)`: interface `i` requires member `m`. -/
  reqs   : List (Nat × Nat) := []
  /-- `(i, t, j)`: interface `i` requires `associatedtype A_t : j`. -/
  assocs : List (Nat × Nat × Nat) := []
  /-- `(i, m, body)`: interface `i` gives requirement `m` a default body. -/
  dflts  : List (Nat × Nat × Expr) := []
  /-- `(c, m, body)`: type `c` provides member `m` (own body or plain extension). -/
  mems   : List (Nat × Nat × Expr) := []
  /-- `(c, t, c')`: type `c` defines `A_t` as type `c'`. -/
  atys   : List (Nat × Nat × Nat) := []
  /-- `(c, i)`: type `c` conforms to `i` (declared, inherited, or by a generic extension). -/
  confs  : List (Nat × Nat) := []
  /-- `(i, m, body)`: a member `m` of `extension<T : i> T { .. }` (or `.. T : J { .. }`). -/
  gexts  : List (Nat × Nat × Expr) := []
  /-- generic function `f` is `(constraints, body)`. -/
  gfuns  : List (List Nat × Expr) := []
  deriving Repr, Inhabited

namespace Program

def conforms (P : Program) (c i : Nat) : Bool := P.confs.contains (c, i)

def isReq (P : Program) (i m : Nat) : Bool := P.reqs.contains (i, m)

/-- `i` is `k` or inherits it. -/
def anc (P : Program) (i k : Nat) : Bool := i == k || P.supers.contains (i, k)

/-- A body checked under the constraints `is` can see interface `k`. -/
def sees (P : Program) (is : List Nat) (k : Nat) : Bool := is.any (fun i => P.anc i k)

/-- The interface, visible from `is`, that requires `m`. -/
def reqOwner (P : Program) (is : List Nat) (m : Nat) : Option Nat :=
  (P.reqs.find? (fun r => r.2 == m && P.sees is r.1)).map (·.1)

def provided (P : Program) (c m : Nat) : List Expr :=
  (P.mems.filter (fun e => e.1 == c && e.2.1 == m)).map (·.2.2)

def gextFind (P : Program) (p : Nat → Bool) (m : Nat) : Option (Nat × Nat × Expr) :=
  P.gexts.find? (fun e => e.2.1 == m && p e.1)

def dfltFind (P : Program) (p : Nat → Bool) (m : Nat) : Option (Nat × Nat × Expr) :=
  P.dflts.find? (fun e => e.2.1 == m && p e.1)

def atyFind (P : Program) (c t : Nat) : Option Nat :=
  (P.atys.find? (fun e => e.1 == c && e.2.1 == t)).map (·.2.2)

def assocFind (P : Program) (p : Nat → Bool) (t : Nat) : Option (Nat × Nat × Nat) :=
  P.assocs.find? (fun e => e.2.1 == t && p e.1)

end Program

open Program

/-- Source-level resolution of `c.m` (as in `Core`). -/
def resolveS (P : Program) (c m : Nat) : Option Expr :=
  match P.provided c m with
  | [b] => some b
  | [] =>
    match P.gextFind (P.conforms c) m with
    | some g => some g.2.2
    | none =>
      match P.dfltFind (fun i => P.conforms c i && P.isReq i m) m with
      | some d => some d.2.2
      | none => none
  | _ :: _ :: _ => none

def evalS (P : Program) : Nat → Nat → Int → Expr → Option Int
  | 0, _, _, _ => none
  | n + 1, c, x, e =>
    match e with
    | .lit k => some k
    | .arg => some x
    | .add a b => do
      let u ← evalS P n c x a
      let v ← evalS P n c x b
      pure (u + v)
    | .mul a b => do
      let u ← evalS P n c x a
      let v ← evalS P n c x b
      pure (u * v)
    | .self m a => do
      let v ← evalS P n c x a
      let b ← resolveS P c m
      evalS P n c v b
    | .on c' m a => do
      let v ← evalS P n c x a
      let b ← resolveS P c' m
      evalS P n c' v b
    | .assoc t m a => do
      let v ← evalS P n c x a
      let c' ← P.atyFind c t
      let b ← resolveS P c' m
      evalS P n c' v b
    | .gen f a => do
      let v ← evalS P n c x a
      let (cs, b) ← P.gfuns[f]?
      if cs.all (P.conforms c) then evalS P n c v b else none
    | .genAt f c' a => do
      let v ← evalS P n c x a
      let (cs, b) ← P.gfuns[f]?
      if cs.all (P.conforms c') then evalS P n c' v b else none

inductive Env where
  | con (c : Nat)
  | dict (c : Nat) (is : List Nat)
  deriving Repr, DecidableEq

def Env.ty : Env → Nat
  | .con c => c
  | .dict c _ => c

/-- Witness-table entry for requirement `m` of `c : k`: the first member `c` provides, else
a generic-extension member that applies to `c`, else the default of `k`. -/
def witness (P : Program) (c k m : Nat) : Option (Expr × Env) :=
  match P.provided c m with
  | b :: _ => some (b, .con c)
  | [] =>
    match P.gextFind (P.conforms c) m with
    | some g => some (g.2.2, .dict c [g.1])
    | none =>
      match P.dfltFind (fun k' => k' == k) m with
      | some d => some (d.2.2, .dict c [k])
      | none => none

def resolveD (P : Program) : Env → Nat → Option (Expr × Env)
  | .con c, m =>
    match P.provided c m with
    | [b] => some (b, .con c)
    | [] =>
      match P.gextFind (P.conforms c) m with
      | some g => some (g.2.2, .dict c [g.1])
      | none =>
        match P.dfltFind (fun i => P.conforms c i && P.isReq i m) m with
        | some d => some (d.2.2, .dict c [d.1])
        | none => none
    | _ :: _ :: _ => none
  | .dict c is, m =>
    match P.reqOwner is m with
    | some k => witness P c k m
    | none =>
      match P.gextFind (P.sees is) m with
      | some g => some (g.2.2, .dict c [g.1])
      | none => none

/-- The environment in which a call on associated type `t` of the receiver is resolved. -/
def assocEnv (P : Program) : Env → Nat → Option Env
  | .con c, t => (P.atyFind c t).map Env.con
  | .dict c is, t => do
    let c' ← P.atyFind c t
    let (_, _, j) ← P.assocFind (P.sees is) t
    pure (.dict c' [j])

def evalD (P : Program) : Nat → Env → Int → Expr → Option Int
  | 0, _, _, _ => none
  | n + 1, env, x, e =>
    match e with
    | .lit k => some k
    | .arg => some x
    | .add a b => do
      let u ← evalD P n env x a
      let v ← evalD P n env x b
      pure (u + v)
    | .mul a b => do
      let u ← evalD P n env x a
      let v ← evalD P n env x b
      pure (u * v)
    | .self m a => do
      let v ← evalD P n env x a
      let (b, env') ← resolveD P env m
      evalD P n env' v b
    | .on c' m a => do
      let v ← evalD P n env x a
      let (b, env') ← resolveD P (.con c') m
      evalD P n env' v b
    | .assoc t m a => do
      let v ← evalD P n env x a
      let ae ← assocEnv P env t
      let (b, env') ← resolveD P ae m
      evalD P n env' v b
    | .gen f a => do
      let v ← evalD P n env x a
      let (cs, b) ← P.gfuns[f]?
      match env with
      | .con c => if cs.all (P.conforms c) then evalD P n (.dict c cs) v b else none
      | .dict c is => if cs.all (P.sees is) then evalD P n (.dict c cs) v b else none
    | .genAt f c' a => do
      let v ← evalD P n env x a
      let (cs, b) ← P.gfuns[f]?
      if cs.all (P.conforms c') then evalD P n (.dict c' cs) v b else none

/-- `m` can be called on a type parameter constrained by `is`. -/
def callable (P : Program) (is : List Nat) (m : Nat) : Bool :=
  (P.reqOwner is m).isSome || P.gexts.any (fun g => P.sees is g.1 && g.2.1 == m)

/-- A body checked under the constraints `is`. -/
def typed (P : Program) (is : List Nat) : Expr → Bool
  | .lit _ => true
  | .arg => true
  | .add a b => typed P is a && typed P is b
  | .mul a b => typed P is a && typed P is b
  | .self m a => callable P is m && typed P is a
  | .on _ _ a => typed P is a
  | .assoc t m a =>
    (match P.assocFind (P.sees is) t with
     | some (_, _, j) => callable P [j] m
     | none => false) && typed P is a
  | .gen f a =>
    (match P.gfuns[f]? with
     | some fb => fb.1.all (P.sees is)
     | none => false) && typed P is a
  | .genAt _ _ a => typed P is a

/-- Well-formedness of the extended calculus.

* `coherent`, `gextUnique`, `reqUnique`, typed bodies: as in `Core`.
* `gextFresh` (weaker than in `Core`): a generic-extension member that shares its name with
  a member some type provides must be visible as a requirement from the extension's own
  interface, i.e. it acts as a default for that requirement.
* `supTrans`: inheritance is transitive.
* `confSup`: conformance is inherited (`c : I` and `I : J` give `c : J`).
* `assocSat`: a type that conforms to an interface with `associatedtype A : J` defines `A`
  as a type that conforms to `J`. -/
structure WF (P : Program) : Prop where
  coherent : (P.mems.map (fun e => (e.1, e.2.1))).Nodup
  gextFresh : ∀ g ∈ P.gexts, ∀ e ∈ P.mems, e.2.1 = g.2.1 → (P.reqOwner [g.1] g.2.1).isSome = true
  gextUnique : ∀ g₁ ∈ P.gexts, ∀ g₂ ∈ P.gexts, g₁.2.1 = g₂.2.1 → g₁.1 = g₂.1
  reqUnique : ∀ r₁ ∈ P.reqs, ∀ r₂ ∈ P.reqs, r₁.2 = r₂.2 → r₁.1 = r₂.1
  supTrans : ∀ a ∈ P.supers, ∀ b ∈ P.supers, a.2 = b.1 → (a.1, b.2) ∈ P.supers
  confSup : ∀ c ∈ P.confs, ∀ s ∈ P.supers, c.2 = s.1 → (c.1, s.2) ∈ P.confs
  assocSat : ∀ c ∈ P.confs, ∀ a ∈ P.assocs, a.1 = c.2 →
    (match P.atyFind c.1 a.2.1 with
     | some c' => P.conforms c' a.2.2
     | none => false) = true
  typedDflts : ∀ d ∈ P.dflts, typed P [d.1] d.2.2 = true
  typedGexts : ∀ g ∈ P.gexts, typed P [g.1] g.2.2 = true
  typedGfuns : ∀ f ∈ P.gfuns, typed P f.1 f.2 = true

end Slang.Generics.Ext

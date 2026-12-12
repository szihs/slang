/-
A small calculus of interfaces, conforming types, extensions and generic functions,
with two semantics:

* `evalS` -- specialization by substitution.  A generic body is run with its type
  parameter replaced by the concrete type, and every method call on a concrete type is
  resolved by the source-level member rule (`resolveS`): a member the type provides
  (its own body or a plain `extension`), else a member of a generic extension
  `extension<T : I> T { ... }` that applies to it, else an interface default.  The
  precedence of the concrete member over the generic-extension member is the spec's rule
  (types-extension.md:296-298); a default being replaced by a member the type provides is
  user guide 06-interfaces-generics.md:51.

* `evalD` -- dictionary passing.  A generic body (generic function, interface default,
  generic-extension member) is run against a witness `dict c i` for "type `c` conforms to
  interface `i`".  A call on the type parameter is resolved when the body is checked:
  a requirement of `i` goes through the witness table of `(c, i)` (`witness`), any other
  name must be a member of a generic extension on `i`.  This is how the compiler checks a
  generic before specialization (spec generics.md:365-367) and what its witness tables
  implement.

Methods take one `Int` argument and return an `Int`; values carry no fields, so a
receiver is just its type.  Every evaluation step costs one unit of fuel in both
semantics, so they can be compared for every fuel.

Names of interfaces, types, members and generic functions are natural numbers.
-/
namespace Slang.Generics

inductive Expr where
  | lit (k : Int)
  | arg                                   -- the method argument `x`
  | add (a b : Expr)
  | mul (a b : Expr)
  | self (m : Nat) (a : Expr)             -- `this.m(a)` / `t.m(a)` on the current receiver type
  | on (c : Nat) (m : Nat) (a : Expr)     -- `C(..).m(a)` on concrete type `c`
  | gen (f : Nat) (a : Expr)              -- generic function `f<T>(a)` with `T` = current receiver type
  | genAt (f : Nat) (c : Nat) (a : Expr)  -- generic function `f<C>(a)`
  deriving Repr, DecidableEq, Inhabited

structure Program where
  /-- `(i, m)`: interface `i` requires member `m`. -/
  reqs  : List (Nat × Nat) := []
  /-- `(i, m, body)`: interface `i` gives requirement `m` a default body. -/
  dflts : List (Nat × Nat × Expr) := []
  /-- `(c, m, body)`: type `c` provides member `m`, in its own body or in a plain extension
  (including the block of an `extension C : I`). -/
  mems  : List (Nat × Nat × Expr) := []
  /-- `(c, i)`: type `c` declares conformance to `i` (in its declaration or an extension). -/
  confs : List (Nat × Nat) := []
  /-- `(i, m, body)`: `extension<T : i> T { m }`. -/
  gexts : List (Nat × Nat × Expr) := []
  /-- generic function number `f` is `gfuns[f] = (i, body)`: `int f<T : i>(int x) { body }`. -/
  gfuns : List (Nat × Expr) := []
  deriving Repr, Inhabited

namespace Program

def conforms (P : Program) (c i : Nat) : Bool := P.confs.contains (c, i)

def isReq (P : Program) (i m : Nat) : Bool := P.reqs.contains (i, m)

/-- The members named `m` that type `c` provides, in declaration order. -/
def provided (P : Program) (c m : Nat) : List Expr :=
  (P.mems.filter (fun e => e.1 == c && e.2.1 == m)).map (·.2.2)

/-- First generic-extension member named `m` whose constraint satisfies `p`. -/
def gextFind (P : Program) (p : Nat → Bool) (m : Nat) : Option (Nat × Nat × Expr) :=
  P.gexts.find? (fun e => e.2.1 == m && p e.1)

/-- First default body for `m` from an interface satisfying `p`. -/
def dfltFind (P : Program) (p : Nat → Bool) (m : Nat) : Option (Nat × Nat × Expr) :=
  P.dflts.find? (fun e => e.2.1 == m && p e.1)

end Program

open Program

/-- Source-level resolution of `c.m`: the unique provided member, else a generic-extension
member that applies to `c`, else an interface default.  Two provided members with the same
name are ambiguous (`none`), as for a direct call in the compiler (E39999). -/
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

/-- Substitution semantics: `c` is the concrete receiver type of the body being run. -/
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
    | .gen f a => do
      let v ← evalS P n c x a
      let (i, b) ← P.gfuns[f]?
      if P.conforms c i then evalS P n c v b else none
    | .genAt f c' a => do
      let v ← evalS P n c x a
      let (i, b) ← P.gfuns[f]?
      if P.conforms c' i then evalS P n c' v b else none

/-- Run-time context of the dictionary-passing semantics: a concrete receiver type, or a
type parameter bound to `c` through the witness of `c : i`. -/
inductive Env where
  | con (c : Nat)
  | dict (c i : Nat)
  deriving Repr, DecidableEq

def Env.ty : Env → Nat
  | .con c => c
  | .dict c _ => c

/-- The witness-table entry for requirement `m` of `c : i`: the first member `c` provides
(declaration order), else the default of `i`.  A default body is generic over `This : i`. -/
def witness (P : Program) (c i m : Nat) : Option (Expr × Env) :=
  match P.provided c m with
  | b :: _ => some (b, .con c)
  | [] =>
    match P.dfltFind (fun i' => i' == i) m with
    | some d => some (d.2.2, .dict c i)
    | none => none

/-- Resolution in the dictionary semantics.  On a concrete receiver it is the source rule;
on a type parameter bound by `dict c i` it uses only what `i` makes visible. -/
def resolveD (P : Program) : Env → Nat → Option (Expr × Env)
  | .con c, m =>
    match P.provided c m with
    | [b] => some (b, .con c)
    | [] =>
      match P.gextFind (P.conforms c) m with
      | some g => some (g.2.2, .dict c g.1)
      | none =>
        match P.dfltFind (fun i => P.conforms c i && P.isReq i m) m with
        | some d => some (d.2.2, .dict c d.1)
        | none => none
    | _ :: _ :: _ => none
  | .dict c i, m =>
    if P.isReq i m then witness P c i m
    else
      match P.gextFind (fun i' => i' == i) m with
      | some g => some (g.2.2, .dict c i)
      | none => none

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
    | .gen f a => do
      let v ← evalD P n env x a
      let (i, b) ← P.gfuns[f]?
      match env with
      | .con c => if P.conforms c i then evalD P n (.dict c i) v b else none
      | .dict c i' => if i' == i then evalD P n (.dict c i) v b else none
    | .genAt f c' a => do
      let v ← evalD P n env x a
      let (i, b) ← P.gfuns[f]?
      if P.conforms c' i then evalD P n (.dict c' i) v b else none

/-- A body checked under the constraint `T : i` (spec generics.md:365-367): every call on
the type parameter names a requirement of `i` or a member of a generic extension on `i`, and
every generic call that passes `T` on needs exactly `T : i` (the fragment has no interface
inheritance). -/
def typed (P : Program) (i : Nat) : Expr → Bool
  | .lit _ => true
  | .arg => true
  | .add a b => typed P i a && typed P i b
  | .mul a b => typed P i a && typed P i b
  | .self m a => (P.isReq i m || P.gexts.any (fun g => g.1 == i && g.2.1 == m)) && typed P i a
  | .on _ _ a => typed P i a
  | .gen f a =>
    (match P.gfuns[f]? with
     | some fb => fb.1 == i
     | none => false) && typed P i a
  | .genAt _ _ a => typed P i a

/-- Well-formedness conditions under which the two semantics agree.

* `coherent`: a type provides at most one member of each name.  This includes "at most one
  conformance block implements a requirement" and the case the spec leaves undefined
  (types-extension.md:131, a member in both the type and an extension).
* `gextFresh`: a generic-extension member name is not the name of any member a type
  provides, nor of any requirement.  Otherwise the spec's "concrete type takes precedence"
  (types-extension.md:296-298) gives a different member than the one a checked generic
  body resolved to.
* `gextUnique`: two generic-extension members with the same name extend the same interface.
* `reqUnique`: two interfaces never require the same member name.
* `typedBodies`: defaults, generic-extension members and generic functions are typed
  under their own constraint. -/
structure WF (P : Program) : Prop where
  coherent : (P.mems.map (fun e => (e.1, e.2.1))).Nodup
  gextFresh : ∀ g ∈ P.gexts, (∀ e ∈ P.mems, e.2.1 ≠ g.2.1) ∧ (∀ r ∈ P.reqs, r.2 ≠ g.2.1)
  gextUnique : ∀ g₁ ∈ P.gexts, ∀ g₂ ∈ P.gexts, g₁.2.1 = g₂.2.1 → g₁.1 = g₂.1
  reqUnique : ∀ r₁ ∈ P.reqs, ∀ r₂ ∈ P.reqs, r₁.2 = r₂.2 → r₁.1 = r₂.1
  typedDflts : ∀ d ∈ P.dflts, typed P d.1 d.2.2 = true
  typedGexts : ∀ g ∈ P.gexts, typed P g.1 g.2.2 = true
  typedGfuns : ∀ f ∈ P.gfuns, typed P f.1 f.2 = true

end Slang.Generics

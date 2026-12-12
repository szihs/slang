/-
A model of Slang's automatic differentiation (`fwd_diff`, `bwd_diff`) over exact integer
arithmetic.

Values are `Int`. The harness (`formal/tools/diff_diff.py`) only generates Slang programs whose
`float` values are small integers, so every float operation in them is exact and the compiler's
results can be compared digit for digit with this model.

Data shapes. Every Slang value is flattened to scalar slots by the harness: a `float2` is two
slots, a `float[3]` three, a struct one slot per scalar leaf. A variable is therefore a slot
number (`Nat`), and an environment maps slots to values (or to tangents, or to adjoints).

* expressions: constants, slot reads, `+ - *`, unary `-`, `detach(e)`, a call of a two-parameter
  differentiable function inside an expression (`call`), an array read at a run-time index
  `a[ix]` (`sel`; `ix` is an `int` expression, evaluated on primal values only), and
  `(c > 0) ? a : b` with a non-differentiable condition (`cond`);
* statements: assignment to a slot, assignment `a[ix] = e` at a run-time index (`assignSel`),
  sequencing, `if (c > 0)`, a bounded loop with early exit (kept from the first version; loops are
  covered by the DiffFlow model), and a call statement `call m body cin cout` of a differentiable
  function with any number of `in`, `out` and `inout` parameters (copy-in / copy-out, see below).

Slang rules modelled, with their source (docs/user-guide/07-autodiff.md at commit 986e2f3d82):

* forward mode (:92-135, :910-936): every differentiable value travels as a pair (primal,
  differential); the primal part of the result is the ordinary result (:135). `Stmt.fwd`.
* reverse mode (:137-171, :938-982): `Stmt.bwd` maps the adjoint of the state after a statement
  to the adjoint of the state before it.
* the parameter rules of `bwd_diff` (:947-954) and of `fwd_diff` (:918-920): `Fn.bwdDiff`,
  `Fn.fwdDiff` below.
* `detach(e)` (:798-810): the value of `e` without its derivative.
* `no_diff g(x)` for a non-differentiable `g` (:812-844): the harness lowers it to a call whose
  result is read through `detach`.
* `no_diff` parameters (:671-698) and `no_diff` struct fields (:735-776): the slot is not
  differentiable (`Fn.diff` is false; reads inside the body go through `detach`).
* `int` values are not differentiable (:186-195): `int` slots are `no_diff` slots.
* control flow (:897): the derivative of `if` / `?:` is the derivative of the branch the primal
  computation takes.

Calls (`Stmt.call m body cin cout`). The callee has its own slots `0 .. m-1`, all zero on entry.
`cin` lists `(calleeSlot, argument expression)`: every `in` and `inout` scalar argument is
evaluated in the caller and written to the callee slot, in list order. Then the body runs. `cout`
lists `(callerSlot, calleeSlot)`: every `out` and `inout` parameter scalar and every scalar of the
return value is copied back, in list order (a later copy to the same caller slot wins). This is
the copy-in / copy-out reading of Slang parameter passing. The user guide
(02-conventional-features.md:588-598) gives an `out` / `inout` parameter exclusive access to its
argument and calls a program that breaks this undefined; without aliasing, copy-in / copy-out and
by-reference passing give the same result. The model also gives aliased calls a meaning (the
last copy wins); the harness tests those separately and does not count them as defined.
-/
namespace Slang.Diff

/-- An environment (values, tangents or adjoints) indexed by slot number. -/
abbrev Env := Nat → Int

/- `@[noinline]` only affects the compiled oracle: it keeps the value argument evaluated once,
before the closure is built (inlined, the value expression would be re-evaluated at every
lookup). -/
@[noinline] def upd (f : Env) (x : Nat) (v : Int) : Env := fun y => if y = x then v else f y

def vadd (f g : Env) : Env := fun y => f y + g y

def vzero : Env := fun _ => 0

@[noinline] def single (x : Nat) (v : Int) : Env := fun y => if y = x then v else 0

/-- Argument environment for an expression-level call of a two-parameter function. -/
@[noinline] def bind2 (a b : Int) : Env := fun i => if i = 0 then a else if i = 1 then b else 0

/-- The slot read or written by `a[ix]` for an array in slots `base .. base+len-1`, when `ix`
has the value `iv`. The harness only generates in-range indices, where this is `base + iv`. -/
def selSlot (base len : Nat) (iv : Int) : Nat := base + iv.toNat % len

inductive Expr where
  | const : Int → Expr
  | var : Nat → Expr
  | add : Expr → Expr → Expr
  | sub : Expr → Expr → Expr
  | mul : Expr → Expr → Expr
  | neg : Expr → Expr
  /-- `detach(e)` -/
  | detach : Expr → Expr
  /-- `f(a, b)` where `f` is `[Differentiable]` with body `f` over slots 0 and 1. -/
  | call : Expr → Expr → Expr → Expr
  /-- `a[ix]`: array in slots `base .. base+len-1`, index an `int` expression. -/
  | sel : Nat → Nat → Expr → Expr
  /-- `(c > 0) ? a : b`; the condition is evaluated on primal values only. -/
  | cond : Expr → Expr → Expr → Expr
  deriving Repr, Inhabited

namespace Expr

/-- Ordinary (primal) evaluation. -/
def eval : Expr → Env → Int
  | const c, _ => c
  | var i, ρ => ρ i
  | add a b, ρ => eval a ρ + eval b ρ
  | sub a b, ρ => eval a ρ - eval b ρ
  | mul a b, ρ => eval a ρ * eval b ρ
  | neg a, ρ => - eval a ρ
  | detach a, ρ => eval a ρ
  | call f a b, ρ => eval f (bind2 (eval a ρ) (eval b ρ))
  | sel b l ix, ρ => ρ (selSlot b l (eval ix ρ))
  | cond c a b, ρ => if eval c ρ > 0 then eval a ρ else eval b ρ

/-- Forward mode: the differential part of the dual-number evaluation, at primal point `ρ`
with input differentials `t`. -/
def tan : Expr → Env → Env → Int
  | const _, _, _ => 0
  | var i, _, t => t i
  | add a b, ρ, t => tan a ρ t + tan b ρ t
  | sub a b, ρ, t => tan a ρ t - tan b ρ t
  | mul a b, ρ, t => tan a ρ t * eval b ρ + eval a ρ * tan b ρ t
  | neg a, ρ, t => - tan a ρ t
  | detach _, _, _ => 0
  | call f a b, ρ, t => tan f (bind2 (eval a ρ) (eval b ρ)) (bind2 (tan a ρ t) (tan b ρ t))
  | sel b l ix, ρ, t => t (selSlot b l (eval ix ρ))
  | cond c a b, ρ, t => if eval c ρ > 0 then tan a ρ t else tan b ρ t

/-- Reverse mode: the adjoint contributions to every slot when the result of the expression
receives adjoint `s`. -/
def bwd : Expr → Env → Int → Env
  | const _, _, _ => vzero
  | var i, _, s => single i s
  | add a b, ρ, s => vadd (bwd a ρ s) (bwd b ρ s)
  | sub a b, ρ, s => vadd (bwd a ρ s) (bwd b ρ (-s))
  | mul a b, ρ, s => vadd (bwd a ρ (s * eval b ρ)) (bwd b ρ (eval a ρ * s))
  | neg a, ρ, s => bwd a ρ (-s)
  | detach _, _, _ => vzero
  | call f a b, ρ, s =>
      let g := bwd f (bind2 (eval a ρ) (eval b ρ)) s
      vadd (bwd a ρ (g 0)) (bwd b ρ (g 1))
  | sel b l ix, ρ, s => single (selSlot b l (eval ix ρ)) s
  | cond c a b, ρ, s => if eval c ρ > 0 then bwd a ρ s else bwd b ρ s

/-- Every slot read is below `n`; a called body uses only its two parameters; an array lies
inside the first `n` slots and is not empty. -/
def WF : Nat → Expr → Prop
  | _, const _ => True
  | n, var i => i < n
  | n, add a b => WF n a ∧ WF n b
  | n, sub a b => WF n a ∧ WF n b
  | n, mul a b => WF n a ∧ WF n b
  | n, neg a => WF n a
  | n, detach a => WF n a
  | n, call f a b => WF 2 f ∧ WF n a ∧ WF n b
  | n, sel b l ix => 0 < l ∧ b + l ≤ n ∧ WF n ix
  | n, cond c a b => WF n c ∧ WF n a ∧ WF n b

/-- Polynomial expressions: no `detach`, no run-time index, no `?:`. For these the result is a
polynomial in the inputs and forward mode is its derivative (`Expr.taylor`). -/
def Poly : Expr → Prop
  | const _ => True
  | var _ => True
  | add a b => Poly a ∧ Poly b
  | sub a b => Poly a ∧ Poly b
  | mul a b => Poly a ∧ Poly b
  | neg a => Poly a
  | detach _ => False
  | call f a b => Poly f ∧ Poly a ∧ Poly b
  | sel _ _ _ => False
  | cond _ _ _ => False

/-- Expressions with a symbolic derivative (`deriv`): everything but run-time indexing. -/
def NoSel : Expr → Prop
  | const _ => True
  | var _ => True
  | add a b => NoSel a ∧ NoSel b
  | sub a b => NoSel a ∧ NoSel b
  | mul a b => NoSel a ∧ NoSel b
  | neg a => NoSel a
  | detach _ => True
  | call f a b => NoSel f ∧ NoSel a ∧ NoSel b
  | sel _ _ _ => False
  | cond c a b => NoSel c ∧ NoSel a ∧ NoSel b

/-- The symbolic (formal) partial derivative with respect to slot `j` (`detach` has
derivative 0; a `?:` has the derivative of each branch under the same condition). The `sel`
case is never used: `deriv` is only applied to `NoSel` expressions. -/
def deriv : Expr → Nat → Expr
  | const _, _ => const 0
  | var i, j => if i = j then const 1 else const 0
  | add a b, j => add (deriv a j) (deriv b j)
  | sub a b, j => sub (deriv a j) (deriv b j)
  | mul a b, j => add (mul (deriv a j) b) (mul a (deriv b j))
  | neg a, j => neg (deriv a j)
  | detach _, _ => const 0
  | call f a b, j =>
      add (mul (call (deriv f 0) a b) (deriv a j)) (mul (call (deriv f 1) a b) (deriv b j))
  | sel _ _ _, _ => const 0
  | cond c a b, j => cond c (deriv a j) (deriv b j)

end Expr

inductive Stmt where
  | skip : Stmt
  | assign : Nat → Expr → Stmt
  /-- `a[ix] = e` for an array in slots `base .. base+len-1`. -/
  | assignSel : Nat → Nat → Expr → Expr → Stmt
  | seq : Stmt → Stmt → Stmt
  /-- `if (c > 0) a else b` -/
  | ite : Expr → Stmt → Stmt → Stmt
  /-- `for (i = 0; i < k; i++) { if (!(c > 0)) break; body }` -/
  | loop : Nat → Expr → Stmt → Stmt
  /-- Call of a differentiable function whose slots are `0 .. m-1`: copy-in list
  `(calleeSlot, argument)`, body, copy-out list `(callerSlot, calleeSlot)`. -/
  | call : Nat → Stmt → List (Nat × Expr) → List (Nat × Nat) → Stmt
  deriving Repr, Inhabited

/-! ### Copy-in and copy-out of a call -/

/-- Copy-in of the primal arguments into the callee state `σ` (initially all zero). -/
def cinExec : List (Nat × Expr) → Env → Env → Env
  | [], _, σ => σ
  | (j, e) :: r, ρ, σ => cinExec r ρ (upd σ j (e.eval ρ))

/-- Copy-in of the argument tangents. -/
def cinTan : List (Nat × Expr) → Env → Env → Env → Env
  | [], _, _, u => u
  | (j, e) :: r, ρ, t, u => cinTan r ρ t (upd u j (e.tan ρ t))

/-- Transpose of the copy-in: from the adjoint `a` of the callee state after the copy-in, the
adjoint contribution to the caller's slots and the adjoint of the callee state before it. The
list is processed back to front; a later write to the same callee slot hides an earlier one. -/
def cinBwd : List (Nat × Expr) → Env → Env → Env × Env
  | [], _, a => (vzero, a)
  | (j, e) :: r, ρ, a =>
      let p := cinBwd r ρ a
      (vadd p.1 (e.bwd ρ (p.2 j)), upd p.2 j 0)

/-- Copy-out from the callee state `σ` into the caller state (primal or tangent). -/
def coutExec : List (Nat × Nat) → Env → Env → Env
  | [], _, ρ => ρ
  | (x, j) :: r, σ, ρ => coutExec r σ (upd ρ x (σ j))

/-- Transpose of the copy-out: from the caller adjoint after the call, the caller adjoint before
the copy-out (overwritten slots cleared) and the adjoint of the callee state. -/
def coutBwd : List (Nat × Nat) → Env → Env × Env
  | [], w => (w, vzero)
  | (x, j) :: r, w =>
      let p := coutBwd r w
      (upd p.1 x 0, vadd p.2 (single j (p.1 x)))

/-! ### Statements -/

/-- Bounded loop with early exit, generic in the step. -/
def loopExec (c : Expr) (step : Env → Env) : Nat → Env → Env
  | 0, ρ => ρ
  | k + 1, ρ => if c.eval ρ > 0 then loopExec c step k (step ρ) else ρ

def loopFwd (c : Expr) (step : Env → Env → Env × Env) : Nat → Env → Env → Env × Env
  | 0, ρ, t => (ρ, t)
  | k + 1, ρ, t =>
      if c.eval ρ > 0 then
        let p := step ρ t
        loopFwd c step k p.1 p.2
      else (ρ, t)

/-- Reverse sweep of the loop: the adjoint of the later iterations is computed first and then
pulled back through the current iteration (the primal of each iteration is recomputed). -/
def loopBwd (c : Expr) (step : Env → Env) (bstep : Env → Env → Env) : Nat → Env → Env → Env
  | 0, _, w => w
  | k + 1, ρ, w => if c.eval ρ > 0 then bstep ρ (loopBwd c step bstep k (step ρ) w) else w

namespace Stmt

def exec : Stmt → Env → Env
  | skip, ρ => ρ
  | assign x e, ρ => upd ρ x (e.eval ρ)
  | assignSel b l ix e, ρ => upd ρ (selSlot b l (ix.eval ρ)) (e.eval ρ)
  | seq a b, ρ => exec b (exec a ρ)
  | ite c a b, ρ => if c.eval ρ > 0 then exec a ρ else exec b ρ
  | loop k c s, ρ => loopExec c (fun r => exec s r) k ρ
  | call _ body cin cout, ρ => coutExec cout (exec body (cinExec cin ρ vzero)) ρ

/-- Forward mode on statements: (primal, tangent) in, (primal, tangent) out. -/
def fwd : Stmt → Env → Env → Env × Env
  | skip, ρ, t => (ρ, t)
  | assign x e, ρ, t => (upd ρ x (e.eval ρ), upd t x (e.tan ρ t))
  | assignSel b l ix e, ρ, t =>
      let x := selSlot b l (ix.eval ρ)
      (upd ρ x (e.eval ρ), upd t x (e.tan ρ t))
  | seq a b, ρ, t => let p := fwd a ρ t; fwd b p.1 p.2
  | ite c a b, ρ, t => if c.eval ρ > 0 then fwd a ρ t else fwd b ρ t
  | loop k c s, ρ, t => loopFwd c (fun r u => fwd s r u) k ρ t
  | call _ body cin cout, ρ, t =>
      let p := fwd body (cinExec cin ρ vzero) (cinTan cin ρ t vzero)
      (coutExec cout p.1 ρ, coutExec cout p.2 t)

/-- Reverse mode on statements: the adjoint of the state after `s` (at primal input `ρ`) is
mapped to the adjoint of the state before `s`. An assignment `x = e` clears the adjoint of `x`
(the old value of `x` is overwritten) and adds `w x` times the gradient of `e`. -/
def bwd : Stmt → Env → Env → Env
  | skip, _, w => w
  | assign x e, ρ, w => vadd (upd w x 0) (e.bwd ρ (w x))
  | assignSel b l ix e, ρ, w =>
      let x := selSlot b l (ix.eval ρ)
      vadd (upd w x 0) (e.bwd ρ (w x))
  | seq a b, ρ, w => bwd a ρ (bwd b (exec a ρ) w)
  | ite c a b, ρ, w => if c.eval ρ > 0 then bwd a ρ w else bwd b ρ w
  | loop k c s, ρ, w => loopBwd c (fun r => exec s r) (fun r v => bwd s r v) k ρ w
  | call _ body cin cout, ρ, w =>
      let q := coutBwd cout w
      let a0 := bwd body (cinExec cin ρ vzero) q.2
      vadd q.1 (cinBwd cin ρ a0).1

def cinWF (n m : Nat) : List (Nat × Expr) → Prop
  | [] => True
  | (j, e) :: r => j < m ∧ e.WF n ∧ cinWF n m r

def coutWF (n m : Nat) : List (Nat × Nat) → Prop
  | [] => True
  | (x, j) :: r => x < n ∧ j < m ∧ coutWF n m r

def WF : Nat → Stmt → Prop
  | _, skip => True
  | n, assign x e => x < n ∧ e.WF n
  | n, assignSel b l ix e => 0 < l ∧ b + l ≤ n ∧ ix.WF n ∧ e.WF n
  | n, seq a b => WF n a ∧ WF n b
  | n, ite c a b => c.WF n ∧ WF n a ∧ WF n b
  | n, loop _ c s => c.WF n ∧ WF n s
  | n, call m body cin cout => WF m body ∧ cinWF n m cin ∧ coutWF n m cout

def cinPoly : List (Nat × Expr) → Prop
  | [] => True
  | (_, e) :: r => e.Poly ∧ cinPoly r

/-- Straight-line polynomial code: assignments of polynomial expressions, sequencing and calls
of straight-line polynomial functions. -/
def Straight : Stmt → Prop
  | skip => True
  | assign _ e => e.Poly
  | seq a b => Straight a ∧ Straight b
  | call _ body cin _ => Straight body ∧ cinPoly cin
  | _ => False

end Stmt

/-- `sumTo n f = f 0 + ... + f (n-1)` -/
def sumTo : Nat → (Nat → Int) → Int
  | 0, _ => 0
  | n + 1, f => sumTo n f + f n

/-- Dot product of the first `n` components. -/
def dot (n : Nat) (a b : Env) : Int := sumTo n (fun i => a i * b i)

/-! ### Slang functions and the `fwd_diff` / `bwd_diff` interface -/

/-- Parameter direction. -/
inductive Dir where
  | inn | out | inout
  deriving DecidableEq, Repr, Inhabited

/-- A `[Differentiable]` Slang function, flattened to slots. Slots `0 .. k-1` are the scalar
leaves of the parameters, with their direction `dir` and whether they are differentiable
(`diff` is false for `no_diff` parameters, `no_diff` struct fields and `int` values). The slots
with `retSlot` hold the scalars of the return value (written at the end of the body); `retDiff`
says whether that return scalar is differentiable (false for a `no_diff` return type). Every
other slot is a local, zero on entry. -/
structure Fn where
  k : Nat
  dir : Nat → Dir
  diff : Nat → Bool
  retSlot : Nat → Bool
  retDiff : Nat → Bool
  body : Stmt

namespace Fn

/-- The state on entry: `in` and `inout` parameters hold their argument, `out` parameters and
locals are zero (the harness never reads an `out` parameter before writing it). -/
def entry (f : Fn) (x : Env) : Env := fun i => if i < f.k ∧ f.dir i ≠ .out then x i else 0

/-- Tangents on entry to `fwd_diff(f)`: the `.d` of each differentiable `in` / `inout`
parameter (an `out` parameter has no input `.d`, 07-autodiff.md:918-920; a non-differentiable
parameter has no pair, :919). -/
def entryTan (f : Fn) (t : Env) : Env :=
  fun i => if i < f.k ∧ f.dir i ≠ .out ∧ f.diff i = true then t i else 0

/-- The ordinary call: the final state; the caller reads the return slots and the `out` /
`inout` parameters. -/
def run (f : Fn) (x : Env) : Env := f.body.exec (f.entry x)

/-- `fwd_diff(f)`: final (primal, tangent) states. The caller reads `.p` and `.d` of the return
value and of the `out` / `inout` parameters (directions are unchanged, :920). -/
def fwdDiff (f : Fn) (x t : Env) : Env × Env := f.body.fwd (f.entry x) (f.entryTan t)

/-- The output adjoint that `bwd_diff(f)` starts from: `dResult` on the differentiable return
slots (:950), and the passed derivative on each differentiable `out` parameter (an
`in T.Differential` argument, :948) and `inout` parameter (the `.d` of its pair, :949). -/
def seed (f : Fn) (d dRes : Env) : Env := fun i =>
  if f.retSlot i = true then (if f.retDiff i = true then dRes i else 0)
  else if i < f.k ∧ f.dir i ≠ .inn ∧ f.diff i = true then d i else 0

/-- `bwd_diff(f)(..., dResult)`: the `.d` of every argument after the call, given the primal
`.p` values `p` and the `.d` values `d` before the call. The `.d` of a differentiable `in` or
`inout` parameter is replaced by the propagated derivative (:947, :949); every other `.d` is
left as it was (an `out` parameter is passed as `in T.Differential`, :948; a non-differentiable
parameter has no pair, :952-954). The `.p` values are never written (:947, :949), so they are not
an output of this function. -/
def bwdDiff (f : Fn) (p d dRes : Env) : Env := fun i =>
  if i < f.k ∧ f.dir i ≠ .out ∧ f.diff i = true then f.body.bwd (f.entry p) (f.seed d dRes) i
  else d i

end Fn

end Slang.Diff

import Slang.Diff.Theorems

/-
Examples from docs/user-guide/07-autodiff.md evaluated in the model (`decide`), and
counterexamples that show which hypotheses of the theorems in `Theorems.lean` are needed.
-/
namespace Slang.Diff.Examples

open Expr Stmt

/-- A function whose parameters are all `in` and differentiable, returning slot `r`. -/
def simple (k r : Nat) (body : Stmt) : Fn :=
  { k := k, dir := fun _ => .inn, diff := fun _ => true,
    retSlot := fun i => i == r, retDiff := fun _ => true, body := body }

/-- 07-autodiff.md:819-833: `g(x) = 2*x` is not differentiable, `f(x) = no_diff g(x) + x * x`.
The guide says `fwd_diff(f)(diffPair(1.0, 1.0))` returns `{3.0, 2.0}`. -/
def gBody : Expr := mul (const 2) (var 0)
def fNoDiff : Fn := simple 1 1 (assign 1 (add (detach (Expr.call gBody (var 0) (const 0)))
  (mul (var 0) (var 0))))

theorem doc_833 : (fNoDiff.fwdDiff (fun _ => 1) (fun _ => 1)).1 1 = 3 ∧
    (fNoDiff.fwdDiff (fun _ => 1) (fun _ => 1)).2 1 = 2 := by decide

/-- Without `no_diff` (a differentiable `g`) the derivative is 4, as the guide says. -/
def fDiff : Fn := simple 1 1 (assign 1 (add (Expr.call gBody (var 0) (const 0))
  (mul (var 0) (var 0))))
theorem doc_833_if_differentiable : (fDiff.fwdDiff (fun _ => 1) (fun _ => 1)).2 1 = 4 := by
  decide

/-- 07-autodiff.md:33-37: `f(x, y) = x^3 + x^2 - y`, `Df = [3x^2 + 2x, -1]`; at (2, 5):
`[16, -1]`, by forward mode along each axis and by one reverse-mode call. -/
def poly : Fn := simple 2 2 (assign 2 (sub (add (mul (var 0) (mul (var 0) (var 0)))
  (mul (var 0) (var 0))) (var 1)))
def pt : Env := fun i => if i = 0 then 2 else 5
theorem doc_37 : (poly.fwdDiff pt (single 0 1)).2 2 = 16 ∧ (poly.fwdDiff pt (single 1 1)).2 2 = -1 ∧
    poly.bwdDiff pt vzero (single 2 1) 0 = 16 ∧ poly.bwdDiff pt vzero (single 2 1) 1 = -1 := by
  decide

/-- 07-autodiff.md:673-685: `myFunc(no_diff float a, float x) = a * x`: the derivative with
respect to `x` is `a`; nothing is written for `a`. -/
def myFunc : Fn :=
  { simple 2 2 (assign 2 (mul (detach (var 0)) (var 1))) with diff := fun i => i != 0 }
def ax : Env := fun i => if i = 0 then 3 else 7
theorem nodiff_param : (myFunc.fwdDiff ax (fun _ => 1)).2 2 = 3 ∧
    myFunc.bwdDiff ax (fun _ => 100) (single 2 1) 0 = 100 ∧
    myFunc.bwdDiff ax (fun _ => 100) (single 2 1) 1 = 3 := by decide

/-- The smoke test of the harness: `f(x, y) = x*x*y + 3*y` at (2, 5): `fwd_diff` along x gives
`{35, 20}`, `bwd_diff` gives `(20, 7)`. -/
def smoke : Fn := simple 2 2 (assign 2 (add (mul (mul (var 0) (var 0)) (var 1))
  (mul (const 3) (var 1))))
theorem smoke_values : (smoke.fwdDiff pt (single 0 1)).1 2 = 35 ∧
    (smoke.fwdDiff pt (single 0 1)).2 2 = 20 ∧
    smoke.bwdDiff pt vzero (single 2 1) 0 = 20 ∧ smoke.bwdDiff pt vzero (single 2 1) 1 = 7 := by
  decide

/-- Parameter directions (scratch `diff/p1.slang`): `g(inout float a, float b) { a = a * b; }`
at a = 3, b = 4 with `a.d = 1`: `bwd_diff` writes `a.d = 4`, `b.d = 3` and leaves `a.p`
alone (the model never writes `.p`). -/
def gInout : Fn :=
  { k := 2, dir := fun i => if i = 0 then .inout else .inn, diff := fun _ => true,
    retSlot := fun _ => false, retDiff := fun _ => false,
    body := assign 0 (mul (var 0) (var 1)) }
def ab : Env := fun i => if i = 0 then 3 else 4
theorem inout_values : gInout.bwdDiff ab (fun i => if i = 0 then 1 else 50) vzero 0 = 4 ∧
    gInout.bwdDiff ab (fun i => if i = 0 then 1 else 50) vzero 1 = 3 := by decide

/-- A call with an `inout` and an `out` parameter: `h(float u, inout float v, out float w)
{ w = u * v; v = v * 2; return u + w; }` called as `o = h(x, y, z)` in
`f(x, y) { float z; float o = h(x, y, z); return o + y * z; }`. Slots of `f`: x 0, y 1,
z 2, o 3, result 4. Slots of `h`: u 0, v 1, w 2, result 3. -/
def hBody : Stmt :=
  seq (assign 2 (mul (var 0) (var 1)))
    (seq (assign 1 (mul (var 1) (const 2))) (assign 3 (add (var 0) (var 2))))
def fCall : Fn := simple 2 4
  (seq (Stmt.call 4 hBody [(0, var 0), (1, var 1)] [(1, 1), (2, 2), (3, 3)])
    (assign 4 (add (var 3) (mul (var 1) (var 2)))))
/-- At x = 2, y = 5: o = 2 + 10 = 12, y becomes 10, z = 10; result 12 + 100 = 112.
d/dx = 1 + y0 + (2 y0) * y0 = 1 + 5 + 50 = 56; d/dy = x + 2*z + 2*x*y0 ... computed below. -/
theorem call_values : (fCall.fwdDiff pt vzero).1 4 = 112 ∧
    (fCall.fwdDiff pt (single 0 1)).2 4 = 56 ∧
    fCall.bwdDiff pt vzero (single 4 1) 0 = 56 ∧
    (fCall.fwdDiff pt (single 1 1)).2 4 = fCall.bwdDiff pt vzero (single 4 1) 1 := by decide

/-! ## Counterexamples: what the hypotheses are for -/

/-- `Fn.fwdDiff_taylor` needs every non-`out` parameter to be differentiable: with
`myFunc(no_diff a, x) = a * x`, moving `a` by `h` moves the result by `h * x` but `fwd_diff`
reports 0 for that direction. -/
theorem taylor_needs_diff_params :
    myFunc.run (fun i => ax i + 1 * (single 0 1) i) 2 ≠
      myFunc.run ax 2 + 1 * ((myFunc.fwdDiff ax (single 0 1)).2 2 + 1 * 0) := by decide

/-- `Stmt.taylor` needs `Poly` (no `detach`): the guide's own example, where the derivative is
2 while the function `x ↦ 2x + x²` has derivative 4 at 1. -/
theorem taylor_needs_poly : ¬ ∀ h : Int, ∃ r : Int,
    fNoDiff.run (fun _ => 1 + h) 1 = fNoDiff.run (fun _ => 1) 1 +
      h * (fNoDiff.fwdDiff (fun _ => 1) (fun _ => 1)).2 1 + h * h * r := by
  intro hall
  obtain ⟨r, hr⟩ := hall 5
  simp [fNoDiff, simple, Fn.run, Fn.entry, Fn.fwdDiff, Fn.entryTan, Stmt.exec, Stmt.fwd,
    Expr.eval, Expr.tan, gBody, bind2, upd] at hr
  omega

/-- The "ignored" rule for `in` parameters (07-autodiff.md:947) is what makes the adjoint
identity hold: a `bwd_diff` that *added* the propagated derivative to the initial `.d` (as an
accumulating back-propagation would) breaks `Fn.adjoint` as soon as an `in` parameter's `.d` is
not zero. -/
def bwdAcc (f : Fn) (p d dRes : Env) : Env := fun i => d i + f.bwdDiff p d dRes i
theorem accumulate_breaks_adjoint :
    dot 3 (smoke.fwdDiff pt (single 0 1)).2 (smoke.seed (fun _ => 100) (single 2 1)) ≠
      sumTo smoke.k (fun i => single 0 1 i * bwdAcc smoke pt (fun _ => 100) (single 2 1) i) := by
  decide

/-- `Stmt.adjoint` needs `WF n` (every slot the program touches is below `n`): with `n = 1`,
the program `y := x; x := y` (y in slot 1) has `⟨fwd t, w⟩ = t0 w0` but `⟨t, bwd w⟩ = t0 (w0 +
w1)`; the identity fails when `w1 ≠ 0`. In `Fn.adjoint` the seed is zero outside the return
and parameter slots, so this condition only asks that `n` cover the slots the harness assigns. -/
def outOfRange : Stmt := seq (assign 1 (var 0)) (assign 0 (var 1))
theorem adjoint_needs_wf :
    dot 1 (outOfRange.fwd vzero (single 0 1)).2 (fun _ => 1) ≠
      dot 1 (single 0 1) (outOfRange.bwd vzero (fun _ => 1)) := by decide

/-- Aliasing. The theorems do not need it, because the model passes `out` / `inout` arguments by
copy-in / copy-out: `g(inout a, inout b) { a = 2 * a; b = 3 * b; }` called as `g(x, x)` leaves
`x = 3 x` (the copy-out of `b` is last) with derivative 3, consistently in both modes. By
reference it would be `6 x`. Slang calls the aliased call undefined (02-conventional-features.md:
590-598); the harness reports what the compiler does without counting it as a defined case. -/
def gAlias : Stmt := seq (assign 0 (mul (const 2) (var 0))) (assign 1 (mul (const 3) (var 1)))
def fAlias : Fn := simple 1 1
  (seq (Stmt.call 2 gAlias [(0, var 0), (1, var 0)] [(0, 0), (0, 1)]) (assign 1 (var 0)))
theorem alias_copy_semantics : fAlias.run (fun _ => 5) 1 = 15 ∧
    (fAlias.fwdDiff (fun _ => 5) (fun _ => 1)).2 1 = 3 ∧
    fAlias.bwdDiff (fun _ => 5) vzero (single 1 1) 0 = 3 := by decide

end Slang.Diff.Examples

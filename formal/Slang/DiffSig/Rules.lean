/-
The checking rules for the body of a `[Differentiable]` function (guide 07-autodiff.md:778-881,
design note types.md:332-383), over a small expression language, with the forward-mode value of
an expression (exact integers) so that accepted programs can also be run.

The function under test is

  struct H : IDifferentiable { no_diff float m; float o; }
  [Differentiable] float fd(float y) { return y * y; }      // differentiable
  float gn(float y) { return 2.0 * y; }                      // not differentiable, float parameter
  float gi(int k) { return 2.0 * float(k); }                 // not differentiable, int parameter
  [TreatAsDifferentiable] float ta(float y) { return 3.0 * y; }

  [Differentiable]
  float f(float x0, no_diff float x1) { H h; h.m = 0.0; h.o = 0.0;
      float l = <dead>; h.m = <store>; return <ret> + h.m; }

Rules (each from the documents):
* a value carries a derivative if it depends on `x0` through operations that propagate one
  (types.md:380); `detach(e)` (guide:798-810), `no_diff g(e)` (guide:833-842), a call of a
  non-differentiable function, a `[TreatAsDifferentiable]` function (guide:848) and `x1`
  (guide:673) carry none; a `[TreatAsDifferentiable]` call counts as a differentiable call for
  this check (guide:848: "considered as differentiable functions by the type-system"), so its
  result carries a derivative for the checking rules although its derivative value is 0;
* a call of a non-differentiable function whose argument carries a derivative is an error when
  its result is needed for the derivative (guide:814, :844; types.md:381-382); an unused result is
  not needed (guide:844);
* storing a value that carries a derivative into a non-differentiable location is an error,
  whether or not the location is read later (guide:798: "any assignments").
-/
namespace Slang.DiffSig.Rules

inductive Ex where
  | x0 | x1
  | lit (k : Int)
  | add (a b : Ex)
  | mul (a b : Ex)
  | callD (a : Ex)        -- fd(a)
  | callN (a : Ex)        -- gn(a)
  | callNI (a : Ex)       -- gi(int(a))
  | noDiff (a : Ex)       -- no_diff gn(a)
  | detach (a : Ex)       -- detach(a)
  | treat (a : Ex)        -- ta(a)
  deriving Repr, Inhabited

def carries : Ex → Bool
  | .x0 => true
  | .x1 => false
  | .lit _ => false
  | .add a b => carries a || carries b
  | .mul a b => carries a || carries b
  | .callD a => carries a
  | .callN _ => false
  | .callNI _ => false
  | .noDiff _ => false
  | .detach _ => false
  | .treat a => carries a

/-- Errors in `e`; `needed` says whether the derivative of `e` is used. -/
def err (needed : Bool) : Ex → Bool
  | .x0 | .x1 | .lit _ => false
  | .add a b => err needed a || err needed b
  | .mul a b => err needed a || err needed b
  | .callD a => err true a        -- types.md:381: operands of a differentiable call expect one
  | .callN a => (needed && carries a) || err false a
  | .callNI a => err false a      -- guide:844: no differentiable parameter
  | .noDiff a => err false a
  | .detach a => err false a
  | .treat a => err true a        -- a differentiable call for the checker (guide:848)

structure Body where
  dead : Ex
  store : Ex
  ret : Ex
  deriving Repr, Inhabited

def Body.rejected (b : Body) : Bool :=
  err false b.dead || carries b.store || err false b.store || err true b.ret

/-- Forward-mode value: (primal, derivative) for inputs x0 = (v0, d0), x1 = v1. -/
def fwd (v0 d0 v1 : Int) : Ex → Int × Int
  | .x0 => (v0, d0)
  | .x1 => (v1, 0)
  | .lit k => (k, 0)
  | .add a b => let (p, d) := fwd v0 d0 v1 a; let (q, e) := fwd v0 d0 v1 b; (p + q, d + e)
  | .mul a b => let (p, d) := fwd v0 d0 v1 a; let (q, e) := fwd v0 d0 v1 b; (p * q, d * q + p * e)
  | .callD a => let (p, d) := fwd v0 d0 v1 a; (p * p, 2 * p * d)
  | .callN a => (2 * (fwd v0 d0 v1 a).1, 0)
  | .callNI a => (2 * (fwd v0 d0 v1 a).1, 0)    -- int(a) is exact: the harness keeps a integral
  | .noDiff a => (2 * (fwd v0 d0 v1 a).1, 0)
  | .detach a => ((fwd v0 d0 v1 a).1, 0)
  | .treat a => (3 * (fwd v0 d0 v1 a).1, 0)

/-- The value of `f` under `fwd_diff`: `ret + h.m` with `h.m = store` (no derivative). -/
def Body.fwdResult (b : Body) (v0 d0 v1 : Int) : Int × Int :=
  let (p, d) := fwd v0 d0 v1 b.ret
  (p + (fwd v0 d0 v1 b.store).1, d)

/-! ## The fixes the guide recommends remove every error -/

/-- Put `no_diff` before every non-differentiable call (guide:833-842). -/
def fixEx : Ex → Ex
  | .x0 => .x0
  | .x1 => .x1
  | .lit k => .lit k
  | .add a b => .add (fixEx a) (fixEx b)
  | .mul a b => .mul (fixEx a) (fixEx b)
  | .callD a => .callD (fixEx a)
  | .callN a => .noDiff (fixEx a)
  | .callNI a => .callNI (fixEx a)
  | .noDiff a => .noDiff (fixEx a)
  | .detach a => .detach (fixEx a)
  | .treat a => .treat (fixEx a)

theorem err_fixEx (needed : Bool) (e : Ex) : err needed (fixEx e) = false := by
  induction e generalizing needed with
  | x0 | x1 | lit _ => rfl
  | add a b iha ihb => simp [fixEx, err, iha, ihb]
  | mul a b iha ihb => simp [fixEx, err, iha, ihb]
  | callD a ih => simp [fixEx, err, ih]
  | callN a ih => simp [fixEx, err, ih]
  | callNI a ih => simp [fixEx, err, ih]
  | noDiff a ih => simp [fixEx, err, ih]
  | detach a ih => simp [fixEx, err, ih]
  | treat a ih => simp [fixEx, err, ih]

/-- With `no_diff` on every non-differentiable call and `detach` on the stored value
(guide:798-810), every body is accepted. -/
theorem fixed_body_accepted (b : Body) :
    ({ dead := fixEx b.dead, store := .detach (fixEx b.store), ret := fixEx b.ret } : Body).rejected
      = false := by
  simp [Body.rejected, err_fixEx, carries, err]

/-- `no_diff` never changes the primal value: `fixEx` keeps the forward primal. -/
theorem fixEx_primal (v0 d0 v1 : Int) (e : Ex) : (fwd v0 d0 v1 (fixEx e)).1 = (fwd v0 d0 v1 e).1 := by
  induction e with
  | x0 | x1 | lit _ => rfl
  | add a b iha ihb => simp [fixEx, fwd, iha, ihb]
  | mul a b iha ihb => simp [fixEx, fwd, iha, ihb]
  | callD a ih => simp [fixEx, fwd, ih]
  | callN a ih => simp [fixEx, fwd, ih]
  | callNI a ih => simp [fixEx, fwd, ih]
  | noDiff a ih => simp [fixEx, fwd, ih]
  | detach a ih => simp [fixEx, fwd, ih]
  | treat a ih => simp [fixEx, fwd, ih]

/-- An expression that carries no derivative has derivative 0 in forward mode (the converse
fails for `[TreatAsDifferentiable]`, whose derivative is 0 although it carries one for the
checking rules). -/
theorem fwd_d_zero_of_not_carries (v0 d0 v1 : Int) (e : Ex) (h : carries e = false) :
    (fwd v0 d0 v1 e).2 = 0 := by
  induction e with
  | x0 => simp [carries] at h
  | x1 | lit _ => rfl
  | add a b iha ihb =>
    simp [carries] at h; simp [fwd, iha h.1, ihb h.2]
  | mul a b iha ihb =>
    simp [carries] at h; simp [fwd, iha h.1, ihb h.2]
  | callD a ih => simp [carries] at h; simp [fwd, ih h]
  | callN _ _ | callNI _ _ | noDiff _ _ | detach _ _ | treat _ _ => rfl

/-! ## The compiler's reading (from `slang-ir-check-differentiability.cpp`, commit 986e2f3d82)

Written after the differential run disagreed with the documents' reading; it is not a
document. `isInstCarryingOverDiff` (:470-545): the result of a call of a differentiable function
(including `[TreatAsDifferentiable]`) carries a derivative whatever its arguments, unless the
callee is `[__readNone]` (no function in the harness is); a `no_diff` parameter carries none.
`shouldCallImpliesNoDiff` (:136-173): a needed call of a non-differentiable function is accepted
only when every argument bound to a differentiable parameter is a constant (`isConstantVal`, after
constant folding), whether or not the argument carries a derivative. The reverse propagation of
the "expects a derivative" set goes through `detach(e)` and starts at the operands of every
differentiable call, used or not. -/

def carriesC : Ex → Bool
  | .x0 => true
  | .x1 | .lit _ => false
  | .add a b | .mul a b => carriesC a || carriesC b
  | .callD _ | .treat _ => true
  | .callN _ | .callNI _ | .noDiff _ | .detach _ => false

def isConstC : Ex → Bool
  | .lit _ => true
  | .add a b | .mul a b => isConstC a && isConstC b
  | _ => false

def errC (needed : Bool) : Ex → Bool
  | .x0 | .x1 | .lit _ => false
  | .add a b | .mul a b => errC needed a || errC needed b
  | .callD a | .treat a => errC true a
  | .callN a => (needed && !isConstC a) || errC false a
  | .detach a => errC needed a     -- `detach` does not stop the reverse propagation
  | .callNI a | .noDiff a => errC false a

def Body.rejectedC (b : Body) : Bool :=
  errC false b.dead || carriesC b.store || errC false b.store || errC true b.ret

theorem errC_mono (e : Ex) : errC false e = true → errC true e = true := by
  induction e with
  | x0 | x1 | lit _ => simp [errC]
  | add a b iha ihb =>
    simp only [errC, Bool.or_eq_true]; intro h; rcases h with h | h
    · exact Or.inl (iha h)
    · exact Or.inr (ihb h)
  | mul a b iha ihb =>
    simp only [errC, Bool.or_eq_true]; intro h; rcases h with h | h
    · exact Or.inl (iha h)
    · exact Or.inr (ihb h)
  | callD _ _ | treat _ _ | callNI _ _ | noDiff _ _ => simp [errC]
  | callN a _ => simp only [errC, Bool.or_eq_true, Bool.and_eq_true]; intro h; rcases h with h | h
                 · exact absurd h.1 (by simp)
                 · exact Or.inr h
  | detach a ih => simp only [errC]; exact ih

theorem const_not_carries (a : Ex) : isConstC a = true → carries a = false := by
  induction a with
  | lit _ => intro _; rfl
  | add x y ihx ihy =>
    intro hk; simp [isConstC] at hk; simp [carries, ihx hk.1, ihy hk.2]
  | mul x y ihx ihy =>
    intro hk; simp [isConstC] at hk; simp [carries, ihx hk.1, ihy hk.2]
  | _ => intro hk; simp [isConstC] at hk

/-- The compiler's reading rejects every body the documents' reading rejects (it is stricter). -/
theorem err_le_errC (needed : Bool) (e : Ex) : err needed e = true → errC needed e = true := by
  induction e generalizing needed with
  | x0 | x1 | lit _ => simp [err]
  | add a b iha ihb =>
    simp only [err, errC, Bool.or_eq_true]; intro h; rcases h with h | h
    · exact Or.inl (iha _ h)
    · exact Or.inr (ihb _ h)
  | mul a b iha ihb =>
    simp only [err, errC, Bool.or_eq_true]; intro h; rcases h with h | h
    · exact Or.inl (iha _ h)
    · exact Or.inr (ihb _ h)
  | callD a ih => simp only [err, errC]; exact ih _
  | treat a ih => simp only [err, errC]; exact ih _
  | callN a ih =>
    simp only [err, errC, Bool.or_eq_true, Bool.and_eq_true]
    intro h; rcases h with ⟨hn, hc⟩ | h
    · left; refine ⟨hn, ?_⟩
      cases hk : isConstC a
      · rfl
      · rw [const_not_carries a hk] at hc; exact absurd hc (by simp)
    · right; exact ih _ h
  | callNI a ih => simp only [err, errC]; exact ih _
  | noDiff a ih => simp only [err, errC]; exact ih _
  | detach a ih =>
    simp only [err, errC]; intro h
    cases needed
    · exact ih _ h
    · exact errC_mono _ (ih _ h)

theorem carries_le_carriesC (e : Ex) : carries e = true → carriesC e = true := by
  induction e with
  | x0 => simp [carriesC]
  | x1 | lit _ => simp [carries]
  | add a b iha ihb =>
    simp only [carries, carriesC, Bool.or_eq_true]; intro h; rcases h with h | h
    · exact Or.inl (iha h)
    · exact Or.inr (ihb h)
  | mul a b iha ihb =>
    simp only [carries, carriesC, Bool.or_eq_true]; intro h; rcases h with h | h
    · exact Or.inl (iha h)
    · exact Or.inr (ihb h)
  | callD _ _ | treat _ _ => simp [carriesC]
  | callN _ _ | callNI _ _ | noDiff _ _ | detach _ _ => simp [carries]

theorem rejected_le_rejectedC (b : Body) : b.rejected = true → b.rejectedC = true := by
  simp only [Body.rejected, Body.rejectedC, Bool.or_eq_true]
  intro h
  rcases h with ((h | h) | h) | h
  · exact Or.inl (Or.inl (Or.inl (err_le_errC _ _ h)))
  · exact Or.inl (Or.inl (Or.inr (carries_le_carriesC _ h)))
  · exact Or.inl (Or.inr (err_le_errC _ _ h))
  · exact Or.inr (err_le_errC _ _ h)

/-- The two readings differ: `gn(detach(x0))` in the result is accepted by the documents'
reading (no derivative goes through the call, guide:844) and rejected by the compiler's. -/
theorem readings_differ :
    ({ dead := .lit 1, store := .lit 1, ret := .callN (.detach .x0) } : Body).rejected = false ∧
    ({ dead := .lit 1, store := .lit 1, ret := .callN (.detach .x0) } : Body).rejectedC = true := by
  decide

end Slang.DiffSig.Rules

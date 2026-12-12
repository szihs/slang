import Slang.DiffRules.Model
/-
Theorems about the derivative rules of `Model.lean`.

For each rule:
(1) the forward rule equals the formal derivative of the built-in's definition (the `ε` part of
    its evaluation at dual numbers), for every input away from the kinks (and for the
    piecewise-linear built-ins also: the function is exactly affine near the point, with the rule
    as its linear part, which is the ordinary derivative);
(2) the backward rule is the transpose of the forward rule (adjoint identity):
    `⟨dOut, fwd(dx)⟩ = ⟨bwd(dOut), dx⟩` for all tangents `dx` and adjoints `dOut`.
At the kinks the theorems state what the source chooses and that forward and backward choose the
same. Where (1) fails (`fmod`, `clamp` with `lo > hi`, `copysign` at `y = 0`) the theorems
state the difference.
-/
namespace Slang.DiffRules
open Num

/-! ## Unfolding the number instances -/

@[simp] theorem d_add (a b : Dual) : Num.add a b = ⟨a.p + b.p, a.d + b.d⟩ := rfl
@[simp] theorem d_sub (a b : Dual) : Num.sub a b = ⟨a.p - b.p, a.d - b.d⟩ := rfl
@[simp] theorem d_mul (a b : Dual) : Num.mul a b = ⟨a.p * b.p, a.p * b.d + a.d * b.p⟩ := rfl
@[simp] theorem d_neg (a : Dual) : Num.neg a = ⟨-a.p, -a.d⟩ := rfl
@[simp] theorem d_div (a b : Dual) :
    Num.div a b = ⟨a.p / b.p, (a.d * b.p - a.p * b.d) / (b.p * b.p)⟩ := rfl
@[simp] theorem d_lit (r : Rat) : (Num.lit r : Dual) = ⟨r, 0⟩ := rfl
@[simp] theorem d_val (a : Dual) : Num.val a = a.p := rfl
@[simp] theorem d_flr (a : Dual) : Num.flr a = ⟨rfloor a.p, 0⟩ := rfl
@[simp] theorem d_trn (a : Dual) : Num.trn a = ⟨rtrunc a.p, 0⟩ := rfl

@[simp] theorem r_add (a b : Rat) : Num.add a b = a + b := rfl
@[simp] theorem r_sub (a b : Rat) : Num.sub a b = a - b := rfl
@[simp] theorem r_mul (a b : Rat) : Num.mul a b = a * b := rfl
@[simp] theorem r_neg (a : Rat) : Num.neg a = -a := rfl
@[simp] theorem r_div (a b : Rat) : Num.div a b = a / b := rfl
@[simp] theorem r_lit (r : Rat) : (Num.lit r : Rat) = r := rfl
@[simp] theorem r_val (a : Rat) : Num.val a = a := rfl

/-! ## Sums -/

theorem gsum_dual (n : Nat) (f : Nat → Dual) :
    gsum n f = ⟨sumN n (fun i => (f i).p), sumN n (fun i => (f i).d)⟩ := by
  induction n with
  | zero => rfl
  | succ n ih => simp only [gsum, sumN, ih, d_add]

theorem gsum_rat (n : Nat) (f : Nat → Rat) : gsum n f = sumN n f := by
  induction n with
  | zero => rfl
  | succ n ih => simp only [gsum, sumN, ih, r_add]

theorem sumN_congr (n : Nat) (f g : Nat → Rat) (h : ∀ i, i < n → f i = g i) :
    sumN n f = sumN n g := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [sumN]
    rw [ih (fun i hi => h i (by omega)), h n (by omega)]

theorem sumN_add (n : Nat) (f g : Nat → Rat) :
    sumN n (fun i => f i + g i) = sumN n f + sumN n g := by
  induction n with
  | zero => simp only [sumN]; grind
  | succ n ih => simp only [sumN, ih]; grind

theorem sumN_mul_left (n : Nat) (c : Rat) (f : Nat → Rat) :
    c * sumN n f = sumN n (fun i => c * f i) := by
  induction n with
  | zero => simp only [sumN]; grind
  | succ n ih => simp only [sumN, ← ih]; grind

theorem sumN_mul_right (n : Nat) (c : Rat) (f : Nat → Rat) :
    sumN n f * c = sumN n (fun i => f i * c) := by
  induction n with
  | zero => simp only [sumN]; grind
  | succ n ih => simp only [sumN, ← ih]; grind

theorem sumN_comm (a b : Nat) (f : Nat → Nat → Rat) :
    sumN a (fun i => sumN b (fun j => f i j)) = sumN b (fun j => sumN a (fun i => f i j)) := by
  induction a with
  | zero =>
    simp only [sumN]
    induction b with
    | zero => rfl
    | succ b ih => simp only [sumN, ← ih]; grind
  | succ a ih => simp only [sumN, ih, ← sumN_add]

theorem mul_add_rat (a b c : Rat) : a * (b + c) = a * b + a * c := by grind

/-! ## abs -/

theorem abs_fwd_eq_deriv (x dx : Rat) (hx : x ≠ 0) :
    (fAbs (⟨x, dx⟩ : Dual)).d = absFwd x dx := by
  simp only [fAbs, absFwd, sgn, d_val, d_neg]
  (repeat' split) <;> grind

/-- Away from 0, `abs` is exactly affine near `x` with linear part `absFwd x`. -/
theorem abs_local_affine (x : Rat) (hx : x ≠ 0) :
    ∃ δ : Rat, 0 < δ ∧ ∀ h : Rat, -δ < h → h < δ →
      fAbs (x + h) = fAbs x + absFwd x h := by
  refine ⟨if x < 0 then -x else x, by (repeat' split) <;> grind, ?_⟩
  intro h h1 h2
  simp only [fAbs, absFwd, sgn, r_val, r_neg]
  (repeat' split) <;> grind

theorem abs_adjoint (x dx u : Rat) : u * absFwd x dx = absBwd x u * dx := by
  simp only [absFwd, absBwd]; grind

/-- At the kink the source chooses 0 in both directions. -/
theorem abs_kink (dx u : Rat) : absFwd 0 dx = 0 ∧ absBwd 0 u = 0 := by
  simp [absFwd, absBwd, sgn]

/-! ## saturate -/

theorem sat_fwd_eq_deriv (x dx : Rat) :
    (fSat (⟨x, dx⟩ : Dual)).d = satFwd x dx := by
  simp only [fSat, fClamp, fMin, fMax, satFwd, d_val, d_lit]
  (repeat' split) <;> grind

theorem sat_local_affine (x : Rat) (h0 : x ≠ 0) (h1 : x ≠ 1) :
    ∃ δ : Rat, 0 < δ ∧ ∀ h : Rat, -δ < h → h < δ →
      fSat (x + h) = fSat x + satFwd x h := by
  refine ⟨if x < 0 then -x else if x > 1 then x - 1 else if x < 1/2 then x else 1 - x,
    by (repeat' split) <;> grind, ?_⟩
  intro h ha hb
  simp only [fSat, fClamp, fMin, fMax, satFwd, r_val, r_lit]
  (repeat' split) <;> grind

theorem sat_adjoint (x dx u : Rat) : u * satFwd x dx = satBwd x u * dx := by
  simp only [satFwd, satBwd]; (repeat' split) <;> grind

/-- At 0 and 1 the source passes the tangent through, in both directions. -/
theorem sat_kinks (dx u : Rat) :
    satFwd 0 dx = dx ∧ satFwd 1 dx = dx ∧ satBwd 0 u = u ∧ satBwd 1 u = u := by
  simp only [satFwd, satBwd]; grind

/-! ## max and min -/

theorem max_fwd_eq_deriv (x y dx dy : Rat) (h : x ≠ y) :
    (fMax (⟨x, dx⟩ : Dual) ⟨y, dy⟩).d = maxFwd x y dx dy := by
  simp only [fMax, maxFwd, d_val]
  (repeat' split) <;> grind

theorem max_local_affine (x y : Rat) (hxy : x ≠ y) :
    ∃ δ : Rat, 0 < δ ∧ ∀ hx hy : Rat, -δ < hx → hx < δ → -δ < hy → hy < δ →
      fMax (x + hx) (y + hy) = fMax x y + maxFwd x y hx hy := by
  refine ⟨(if x < y then y - x else x - y) / 2, by (repeat' split) <;> grind, ?_⟩
  intro hx hy a b c d
  simp only [fMax, maxFwd, r_val]
  (repeat' split) <;> grind

theorem max_adjoint (x y dx dy u : Rat) :
    u * maxFwd x y dx dy = (maxBwd x y u).1 * dx + (maxBwd x y u).2 * dy := by
  simp only [maxFwd, maxBwd]
  (repeat' split) <;> grind

/-- At a tie both directions split the derivative evenly. -/
theorem max_tie (x dx dy u : Rat) :
    maxFwd x x dx dy = (dx + dy) / 2 ∧ maxBwd x x u = (u / 2, u / 2) := by
  simp [maxFwd, maxBwd]

theorem min_fwd_eq_deriv (x y dx dy : Rat) (h : x ≠ y) :
    (fMin (⟨x, dx⟩ : Dual) ⟨y, dy⟩).d = minFwd x y dx dy := by
  simp only [fMin, minFwd, d_val]
  (repeat' split) <;> grind

theorem min_local_affine (x y : Rat) (hxy : x ≠ y) :
    ∃ δ : Rat, 0 < δ ∧ ∀ hx hy : Rat, -δ < hx → hx < δ → -δ < hy → hy < δ →
      fMin (x + hx) (y + hy) = fMin x y + minFwd x y hx hy := by
  refine ⟨(if x < y then y - x else x - y) / 2, by (repeat' split) <;> grind, ?_⟩
  intro hx hy a b c d
  simp only [fMin, minFwd, r_val]
  (repeat' split) <;> grind

theorem min_adjoint (x y dx dy u : Rat) :
    u * minFwd x y dx dy = (minBwd x y u).1 * dx + (minBwd x y u).2 * dy := by
  simp only [minFwd, minBwd]
  (repeat' split) <;> grind

theorem min_tie (x dx dy u : Rat) :
    minFwd x x dx dy = (dx + dy) / 2 ∧ minBwd x x u = (u / 2, u / 2) := by
  simp [minFwd, minBwd]

/-! ## clamp -/

theorem clamp_fwd_eq_deriv (x lo hi dx dlo dhi : Rat) (hb : lo < hi) :
    (fClamp (⟨x, dx⟩ : Dual) ⟨lo, dlo⟩ ⟨hi, dhi⟩).d = clampFwd x lo hi dx dlo dhi := by
  simp only [fClamp, fMin, fMax, clampFwd, d_val]
  (repeat' split) <;> grind

theorem clamp_adjoint (x lo hi dx dlo dhi u : Rat) (hb : lo ≤ hi) :
    u * clampFwd x lo hi dx dlo dhi =
      (clampBwd x lo hi u).1 * dx + (clampBwd x lo hi u).2.1 * dlo + (clampBwd x lo hi u).2.2 * dhi := by
  simp only [clampFwd, clampBwd]
  (repeat' split) <;> grind

/-- With the bounds the wrong way round (`hi < lo`) and `hi < x < lo`, forward and backward
disagree: the forward rule gives `dlo`, the backward rule sends `dOut` to both `lo` and `hi`. -/
theorem clamp_inverted_fwd_bwd_disagree (x lo hi dx dlo dhi u : Rat) (h1 : hi < x) (h2 : x < lo) :
    clampFwd x lo hi dx dlo dhi = dlo ∧ clampBwd x lo hi u = (0, u, u) := by
  simp only [clampFwd, clampBwd]
  refine ⟨?_, ?_⟩ <;> (repeat' split) <;> grind

/-- With the bounds the wrong way round (`hi < lo`) and `x < lo`, `clamp` returns `hi` (it is
`min(max(x, lo), hi)`), so its derivative is `dhi`; the source rule gives `dlo`. -/
theorem clamp_inverted_bounds (x lo hi dx dlo dhi : Rat) (hb : hi < lo) (hx : x < lo) :
    fClamp x lo hi = hi ∧
    (fClamp (⟨x, dx⟩ : Dual) ⟨lo, dlo⟩ ⟨hi, dhi⟩).d = dhi ∧
    clampFwd x lo hi dx dlo dhi = dlo := by
  simp only [fClamp, fMin, fMax, clampFwd, d_val, r_val]
  refine ⟨?_, ?_, ?_⟩ <;> split <;> (try split) <;> (try split) <;> grind

/-- At `x = lo` (or `x = hi`) the source gives the whole derivative to `x`, in both directions. -/
theorem clamp_bounds (lo hi dx dlo dhi u : Rat) (hb : lo ≤ hi) :
    clampFwd lo lo hi dx dlo dhi = dx ∧ clampFwd hi lo hi dx dlo dhi = dx ∧
    clampBwd lo lo hi u = (u, 0, 0) ∧ clampBwd hi lo hi u = (u, 0, 0) := by
  simp only [clampFwd, clampBwd]
  refine ⟨?_, ?_, ?_, ?_⟩ <;> (repeat' split) <;> grind

/-! ## lerp, mad, fma -/

theorem lerp_fwd_eq_deriv (x y s dx dy ds : Rat) :
    (fLerp (⟨x, dx⟩ : Dual) ⟨y, dy⟩ ⟨s, ds⟩).d = lerpFwd x y s dx dy ds := by
  simp only [fLerp, lerpFwd, d_add, d_mul, d_sub]; grind

theorem lerp_adjoint (x y s dx dy ds u : Rat) :
    u * lerpFwd x y s dx dy ds =
      (lerpBwd x y s u).1 * dx + (lerpBwd x y s u).2.1 * dy + (lerpBwd x y s u).2.2 * ds := by
  simp only [lerpFwd, lerpBwd]; grind

/-- The backward `lerp` writes `y`'s primal into the pair of `s`; the user guide (07-autodiff.md:977)
says a backward propagation function "will only write propagated derivative to `p2.d` and will
not modify `p2.p`". The written primal differs from `s` whenever `y ≠ s`. -/
theorem lerp_bwd_overwrites_s (x y s : Rat) (h : y ≠ s) : lerpBwdPrimal x y s ≠ s := by
  simp only [lerpBwdPrimal]; exact h

theorem mad_fwd_eq_deriv (x y z dx dy dz : Rat) :
    (fMad (⟨x, dx⟩ : Dual) ⟨y, dy⟩ ⟨z, dz⟩).d = madFwd x y z dx dy dz := by
  simp only [fMad, madFwd, d_add, d_mul]; grind

theorem mad_adjoint (x y z dx dy dz u : Rat) :
    u * madFwd x y z dx dy dz =
      (madBwd x y z u).1 * dx + (madBwd x y z u).2.1 * dy + (madBwd x y z u).2.2 * dz := by
  simp only [madFwd, madBwd]; grind

/-! ## frac and fmod -/

theorem frac_fwd_eq_deriv (x dx : Rat) : (fFrac (⟨x, dx⟩ : Dual)).d = fracFwd x dx := by
  simp only [fFrac, fracFwd, d_sub, d_flr]; grind

theorem frac_adjoint (x dx u : Rat) : u * fracFwd x dx = fracBwd x u * dx := by
  unfold fracFwd fracBwd; grind

/-- The formal derivative of `fmod(x, y) = x - y * trunc(x / y)` is `dx - trunc(x / y) * dy`. -/
theorem fmod_deriv (x y dx dy : Rat) :
    (fFmod (⟨x, dx⟩ : Dual) ⟨y, dy⟩).d = dx - rtrunc (x / y) * dy := by
  simp only [fFmod, d_sub, d_mul, d_trn, d_div]; grind

/-- The source rule drops the `y` term: it equals the derivative exactly when
`trunc(x / y) * dy = 0`, that is when `|x| < |y|` or `dy = 0`. -/
theorem fmod_fwd_vs_deriv (x y dx dy : Rat) :
    (fFmod (⟨x, dx⟩ : Dual) ⟨y, dy⟩).d - fmodFwd x y dx dy = -(rtrunc (x / y) * dy) := by
  rw [fmod_deriv x y dx dy]; simp only [fmodFwd]; grind

/-- Concretely: `fmod(7, 2.5)` has `d/dy = -2`; the source gives 0. -/
theorem floor_14_5 : Rat.floor ((7 : Rat) / (5/2)) = 2 := by
  have e : (7 : Rat) / (5/2) = 4/5 + ((2 : Int) : Rat) := by grind
  rw [e, Rat.floor_add_intCast]
  have h0 : (0 : Int) ≤ Rat.floor (4/5 : Rat) := Rat.le_floor_iff.mpr (by grind)
  have h1 : ¬ ((1 : Int) ≤ Rat.floor (4/5 : Rat)) := by
    intro h; have := Rat.le_floor_iff.mp h; grind
  omega

/-- Concretely: `fmod(7, 2.5)` has `d/dy = -2`; the source gives 0. -/
theorem fmod_counterexample :
    (fFmod (⟨7, 0⟩ : Dual) ⟨5/2, 1⟩).d = -2 ∧ fmodFwd 7 (5/2) 0 1 = 0 := by
  constructor
  · rw [fmod_deriv 7 (5/2) 0 1]
    have : rtrunc ((7 : Rat) / (5/2)) = 2 := by
      unfold rtrunc
      rw [ite_eq_right (by grind), floor_14_5]; rfl
    rw [this]; grind
  · rfl

theorem fmod_adjoint (x y dx dy u : Rat) :
    u * fmodFwd x y dx dy = (fmodBwd x y u).1 * dx + (fmodBwd x y u).2 * dy := by
  simp only [fmodFwd, fmodBwd]; grind

/-! ## copysign -/

theorem copysign_fwd_eq_deriv (x y dx dy : Rat) (hx : x ≠ 0) (hy : y ≠ 0) :
    (fCopysign (⟨x, dx⟩ : Dual) ⟨y, dy⟩).d = copysignFwd x y dx dy := by
  simp only [fCopysign, fAbs, copysignFwd, copysignCoeff, d_val, d_neg]
  (repeat' split) <;> grind

/-- At `y = 0` (positive zero), `copysign(x, 0) = |x|`, whose derivative in `x` is `sgn(x) * dx`;
the source gives 0. (The function jumps across `y = 0`, so as a function of both arguments it has
no derivative there; this is the partial derivative in `x`.) -/
theorem copysign_y_zero (x dx : Rat) (hx : x ≠ 0) :
    (fCopysign (⟨x, dx⟩ : Dual) ⟨0, 0⟩).d = sgn x * dx ∧ copysignFwd x 0 dx 0 = 0 := by
  simp only [fCopysign, fAbs, copysignFwd, copysignCoeff, sgn, d_val, d_neg]
  refine ⟨?_, ?_⟩ <;> (repeat' split) <;> grind

theorem copysign_adjoint (x y dx dy u : Rat) :
    u * copysignFwd x y dx dy = (copysignBwd x y u).1 * dx + (copysignBwd x y u).2 * dy := by
  simp only [copysignFwd, copysignBwd]; grind

/-! ## step (no rule in the source: the compiler rejects it with E41022) -/

/-- Away from the kink `x = e`, the derivative of `step` is 0. -/
theorem step_deriv (e x de dx : Rat) : (fStep (⟨e, de⟩ : Dual) ⟨x, dx⟩).d = 0 := by
  simp only [fStep, d_val]; split <;> rfl

/-! ## dot, cross -/

theorem dot_fwd_eq_deriv (n : Nat) (x y dx dy : Nat → Rat) :
    (fDot n (lift x dx) (lift y dy)).d = dotFwd n x y dx dy := by
  simp only [fDot, gsum_dual, d_mul, lift, dotFwd]
  apply sumN_congr; intro i _; grind

theorem dot_adjoint (n : Nat) (x y dx dy : Nat → Rat) (u : Rat) :
    u * dotFwd n x y dx dy =
      sumN n (fun i => (dotBwd x y u).1 i * dx i) + sumN n (fun i => (dotBwd x y u).2 i * dy i) := by
  simp only [dotFwd, dotBwd, sumN_mul_left, ← sumN_add]
  apply sumN_congr; intro i _; grind

theorem cross_fwd_eq_deriv (a b da db : Nat → Rat) (k : Nat) :
    (fCross (lift a da) (lift b db) k).d = crossFwd a b da db k := by
  simp only [fCross, crossFwd, lift]
  split <;> simp only [d_sub, d_mul] <;> grind

theorem cross_adjoint (a b da db u : Nat → Rat) :
    sumN 3 (fun k => u k * crossFwd a b da db k) =
      sumN 3 (fun k => (crossBwd a b u).1 k * da k) + sumN 3 (fun k => (crossBwd a b u).2 k * db k) := by
  simp only [sumN, crossFwd, crossBwd]; grind

/-! ## mul (three forms) and transpose -/

theorem mulVM_fwd_eq_deriv (n : Nat) (l dl : Nat → Rat) (r dr : Nat → Nat → Rat) (j : Nat) :
    (fMulVM n (lift l dl) (liftM r dr) j).d = mulVMFwd n l dl r dr j := by
  simp only [fMulVM, gsum_dual, d_mul, lift, liftM, mulVMFwd, ← sumN_add]
  apply sumN_congr; intro i _; grind

theorem mulVM_adjoint (n m : Nat) (l dl : Nat → Rat) (r dr : Nat → Nat → Rat) (u : Nat → Rat) :
    sumN m (fun j => u j * mulVMFwd n l dl r dr j) =
      sumN n (fun i => (mulVMBwd m l r u).1 i * dl i) +
      sumN n (fun i => sumN m (fun j => (mulVMBwd m l r u).2 i j * dr i j)) := by
  simp only [mulVMFwd, mulVMBwd]
  have L : sumN m (fun j => u j * (sumN n (fun i => dl i * r i j) + sumN n (fun i => l i * dr i j))) =
      sumN m (fun j => sumN n (fun i => u j * (dl i * r i j))) +
      sumN m (fun j => sumN n (fun i => u j * (l i * dr i j))) := by
    rw [← sumN_add]; apply sumN_congr; intro j _
    rw [mul_add_rat, sumN_mul_left, sumN_mul_left]
  have R1 : sumN n (fun i => sumN m (fun j => r i j * u j) * dl i) =
      sumN m (fun j => sumN n (fun i => u j * (dl i * r i j))) := by
    rw [sumN_comm m n (fun j i => u j * (dl i * r i j))]
    apply sumN_congr; intro i _
    rw [sumN_mul_right]; apply sumN_congr; intro j _; grind
  have R2 : sumN n (fun i => sumN m (fun j => l i * u j * dr i j)) =
      sumN m (fun j => sumN n (fun i => u j * (l i * dr i j))) := by
    rw [sumN_comm m n (fun j i => u j * (l i * dr i j))]
    apply sumN_congr; intro i _; apply sumN_congr; intro j _; grind
  rw [L, R1, R2]

theorem mulMV_fwd_eq_deriv (m : Nat) (l dl : Nat → Nat → Rat) (r dr : Nat → Rat) (i : Nat) :
    (fMulMV m (liftM l dl) (lift r dr) i).d = mulMVFwd m l dl r dr i := by
  simp only [fMulMV, gsum_dual, d_mul, lift, liftM, mulMVFwd, ← sumN_add]
  apply sumN_congr; intro j _; grind

theorem mulMV_adjoint (n m : Nat) (l dl : Nat → Nat → Rat) (r dr : Nat → Rat) (u : Nat → Rat) :
    sumN n (fun i => u i * mulMVFwd m l dl r dr i) =
      sumN n (fun i => sumN m (fun j => (mulMVBwd n l r u).1 i j * dl i j)) +
      sumN m (fun j => (mulMVBwd n l r u).2 j * dr j) := by
  simp only [mulMVFwd, mulMVBwd]
  have L : sumN n (fun i => u i * (sumN m (fun j => dl i j * r j) + sumN m (fun j => l i j * dr j))) =
      sumN n (fun i => sumN m (fun j => u i * (dl i j * r j))) +
      sumN n (fun i => sumN m (fun j => u i * (l i j * dr j))) := by
    rw [← sumN_add]; apply sumN_congr; intro i _
    rw [mul_add_rat, sumN_mul_left, sumN_mul_left]
  have R1 : sumN n (fun i => sumN m (fun j => r j * u i * dl i j)) =
      sumN n (fun i => sumN m (fun j => u i * (dl i j * r j))) := by
    apply sumN_congr; intro i _; apply sumN_congr; intro j _; grind
  have R2 : sumN m (fun j => sumN n (fun i => l i j * u i) * dr j) =
      sumN n (fun i => sumN m (fun j => u i * (l i j * dr j))) := by
    rw [sumN_comm n m (fun i j => u i * (l i j * dr j))]
    apply sumN_congr; intro j _
    rw [sumN_mul_right]; apply sumN_congr; intro i _; grind
  rw [L, R1, R2]

theorem mulMM_fwd_eq_deriv (n : Nat) (l dl r dr : Nat → Nat → Rat) (i j : Nat) :
    (fMulMM n (liftM l dl) (liftM r dr) i j).d = mulMMFwd n l dl r dr i j := by
  simp only [fMulMM, gsum_dual, d_mul, liftM, mulMMFwd, ← sumN_add]
  apply sumN_congr; intro k _; grind

theorem mulMM_adjoint (rr nn cc : Nat) (l dl r dr u : Nat → Nat → Rat) :
    sumN rr (fun i => sumN cc (fun j => u i j * mulMMFwd nn l dl r dr i j)) =
      sumN rr (fun i => sumN nn (fun k => (mulMMBwd rr cc l r u).1 i k * dl i k)) +
      sumN nn (fun k => sumN cc (fun j => (mulMMBwd rr cc l r u).2 k j * dr k j)) := by
  simp only [mulMMFwd, mulMMBwd]
  -- Both sides are the triple sum over (i, j, k) of
  -- `u i j * dl i k * r k j + u i j * l i k * dr k j`.
  have lhs : sumN rr (fun i => sumN cc (fun j => u i j *
        (sumN nn (fun k => dl i k * r k j) + sumN nn (fun k => l i k * dr k j)))) =
      sumN rr (fun i => sumN cc (fun j => sumN nn (fun k => u i j * (dl i k * r k j)))) +
      sumN rr (fun i => sumN cc (fun j => sumN nn (fun k => u i j * (l i k * dr k j)))) := by
    rw [← sumN_add]; apply sumN_congr; intro i _
    rw [← sumN_add]; apply sumN_congr; intro j _
    rw [mul_add_rat, sumN_mul_left, sumN_mul_left]
  have a1 : sumN rr (fun i => sumN nn (fun k => sumN cc (fun j => r k j * u i j) * dl i k)) =
      sumN rr (fun i => sumN cc (fun j => sumN nn (fun k => u i j * (dl i k * r k j)))) := by
    apply sumN_congr; intro i _
    rw [sumN_comm]; apply sumN_congr; intro k _
    rw [sumN_mul_right]; apply sumN_congr; intro j _; grind
  have a2 : sumN nn (fun k => sumN cc (fun j => sumN rr (fun i => l i k * u i j) * dr k j)) =
      sumN rr (fun i => sumN cc (fun j => sumN nn (fun k => u i j * (l i k * dr k j)))) := by
    have s1 : sumN nn (fun k => sumN cc (fun j => sumN rr (fun i => l i k * u i j) * dr k j)) =
        sumN nn (fun k => sumN cc (fun j => sumN rr (fun i => u i j * (l i k * dr k j)))) := by
      apply sumN_congr; intro k _; apply sumN_congr; intro j _
      rw [sumN_mul_right]; apply sumN_congr; intro i _; grind
    rw [s1, sumN_comm nn cc (fun k j => sumN rr (fun i => u i j * (l i k * dr k j)))]
    have s2 : sumN cc (fun j => sumN nn (fun k => sumN rr (fun i => u i j * (l i k * dr k j)))) =
        sumN cc (fun j => sumN rr (fun i => sumN nn (fun k => u i j * (l i k * dr k j)))) := by
      apply sumN_congr; intro j _
      exact sumN_comm nn rr (fun k i => u i j * (l i k * dr k j))
    rw [s2]
    exact sumN_comm cc rr (fun j i => sumN nn (fun k => u i j * (l i k * dr k j)))
  rw [lhs, a1, a2]

/-! ## determinant (the compiler differentiates `__determinant_impl`) -/

/-- The 3×3 formula of `__determinant_impl` is the Leibniz determinant. -/
theorem det3_leibniz (m : Nat → Nat → Rat) :
    fDet 3 m = m 0 0 * m 1 1 * m 2 2 - m 0 0 * m 1 2 * m 2 1 - m 0 1 * m 1 0 * m 2 2
      + m 0 1 * m 1 2 * m 2 0 + m 0 2 * m 1 0 * m 2 1 - m 0 2 * m 1 1 * m 2 0 := by
  simp only [fDet, r_add, r_sub, r_mul]; grind

/-- The 4×4 formula of `__determinant_impl` is the Leibniz determinant (24 terms). -/
theorem det4_leibniz (m : Nat → Nat → Rat) :
    fDet 4 m = m 0 0 * m 1 1 * m 2 2 * m 3 3 - m 0 0 * m 1 1 * m 2 3 * m 3 2 - m 0 0 * m 1 2 * m 2 1 * m 3 3 + m 0 0 * m 1 2 * m 2 3 * m 3 1 + m 0 0 * m 1 3 * m 2 1 * m 3 2 - m 0 0 * m 1 3 * m 2 2 * m 3 1 - m 0 1 * m 1 0 * m 2 2 * m 3 3 + m 0 1 * m 1 0 * m 2 3 * m 3 2 + m 0 1 * m 1 2 * m 2 0 * m 3 3 - m 0 1 * m 1 2 * m 2 3 * m 3 0 - m 0 1 * m 1 3 * m 2 0 * m 3 2 + m 0 1 * m 1 3 * m 2 2 * m 3 0 + m 0 2 * m 1 0 * m 2 1 * m 3 3 - m 0 2 * m 1 0 * m 2 3 * m 3 1 - m 0 2 * m 1 1 * m 2 0 * m 3 3 + m 0 2 * m 1 1 * m 2 3 * m 3 0 + m 0 2 * m 1 3 * m 2 0 * m 3 1 - m 0 2 * m 1 3 * m 2 1 * m 3 0 - m 0 3 * m 1 0 * m 2 1 * m 3 2 + m 0 3 * m 1 0 * m 2 2 * m 3 1 + m 0 3 * m 1 1 * m 2 0 * m 3 2 - m 0 3 * m 1 1 * m 2 2 * m 3 0 - m 0 3 * m 1 2 * m 2 0 * m 3 1 + m 0 3 * m 1 2 * m 2 1 * m 3 0 := by
  simp only [fDet, r_add, r_sub, r_mul]; grind

/-- Matrix `m` with row `r` replaced by row `r` of `dm`. -/
def replaceRow (m dm : Nat → Nat → Rat) (r : Nat) : Nat → Nat → Rat :=
  fun i j => if i = r then dm i j else m i j

/-- The forward derivative the compiler builds from `__determinant_impl` (its dual evaluation) is
the derivative of the determinant, which is multilinear in the rows: the sum over rows `r` of the
determinant with row `r` replaced by the tangent's row `r`. N = 2, 3, 4. -/
theorem det2_deriv (m dm : Nat → Nat → Rat) :
    (fDet 2 (liftM m dm)).d = fDet 2 (replaceRow m dm 0) + fDet 2 (replaceRow m dm 1) := by
  simp only [fDet, liftM, replaceRow, d_sub, d_mul, r_sub, r_mul]; grind

theorem det3_deriv (m dm : Nat → Nat → Rat) :
    (fDet 3 (liftM m dm)).d =
      fDet 3 (replaceRow m dm 0) + fDet 3 (replaceRow m dm 1) + fDet 3 (replaceRow m dm 2) := by
  simp only [fDet, liftM, replaceRow, d_add, d_sub, d_mul, r_add, r_sub, r_mul]; grind

theorem det4_deriv (m dm : Nat → Nat → Rat) :
    (fDet 4 (liftM m dm)).d =
      fDet 4 (replaceRow m dm 0) + fDet 4 (replaceRow m dm 1) + fDet 4 (replaceRow m dm 2) +
      fDet 4 (replaceRow m dm 3) := by
  simp only [fDet, liftM, replaceRow, d_add, d_sub, d_mul, r_add, r_sub, r_mul]; grind

/-! ## reflect (the compiler differentiates `__reflect_impl`) -/

theorem reflect_deriv (k : Nat) (i di nv dn : Nat → Rat) (j : Nat) :
    (fReflect k (lift i di) (lift nv dn) j).d =
      di j - (nv j * (2 * dotFwd k i nv di dn) + dn j * (2 * sumN k (fun t => i t * nv t))) := by
  have hd := dot_fwd_eq_deriv k i nv di dn
  have hp : (fDot k (lift i di) (lift nv dn)).p = sumN k (fun t => i t * nv t) := by
    simp only [fDot, gsum_dual, d_mul, lift]
  simp only [fReflect, d_sub, d_mul, d_lit, lift] at *
  rw [hd, hp]; grind

/-! ## transpose (:1464-1483) -/

theorem transpose_fwd_eq_deriv (m dm : Nat → Nat → Rat) (i j : Nat) :
    (fTranspose (liftM m dm) i j).d = transposeFwd dm i j := by
  simp only [fTranspose, liftM, transposeFwd]

/-- The adjoint identity for an `rr`×`cc` result (the input is `cc`×`rr`). -/
theorem transpose_adjoint (rr cc : Nat) (dm u : Nat → Nat → Rat) :
    sumN rr (fun i => sumN cc (fun j => u i j * transposeFwd dm i j)) =
      sumN cc (fun j => sumN rr (fun i => transposeBwd u j i * dm j i)) := by
  simp only [transposeFwd, transposeBwd]
  rw [sumN_comm]

end Slang.DiffRules

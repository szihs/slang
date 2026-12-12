import Slang.Diff.Core

/-
Theorems about the model in `Core.lean`.

* `Expr.adj`, `Stmt.adjoint`: reverse mode is the transpose of forward mode,
  `⟨fwd(t), w⟩ = ⟨t, bwd(w)⟩`, for every well-formed expression and statement (calls with
  `in` / `out` / `inout` parameters, run-time array indexing, `?:`, `if`, bounded loops and
  `detach` included) and every pair of vectors `t`, `w`.
* `Stmt.fwd_fst`: the primal part of forward mode is the ordinary result.
* `Stmt.fwd_linear`: forward mode is linear in the input tangent.
* `Expr.bwd_eq_deriv`, `Expr.tan_eq_deriv`: on expressions without run-time indexing, reverse
  mode yields `s` times the symbolic gradient and forward mode the symbolic Jacobian row times the
  direction.
* `Expr.taylor`, `Stmt.taylor`, `Fn.fwdDiff_taylor`: on straight-line polynomial code (calls
  included), forward mode is the first-order coefficient of the exact expansion
  `f(x + h v) = f(x) + h · fwd + h² · r` for every integer step `h`; this determines it uniquely,
  so it is the derivative.
* Function level (`Fn`): `fwdDiff_primal`, `fwdDiff_linear`, `adjoint` (the adjoint identity
  for the `fwd_diff` / `bwd_diff` interface with all parameter directions), and the
  parameter-direction rules of `bwd_diff`: `bwdDiff_in_d_ignored`, `bwdDiff_out_primal_unread`,
  `bwdDiff_keeps_other_d`, `fwdDiff_out_tangent_unread`, `fwdDiff_nodiff_tangent_unread`,
  `bwdDiff_jacobian`.
-/
namespace Slang.Diff

/-! ## Sums -/

theorem sumTo_add (n : Nat) (f g : Nat → Int) :
    sumTo n (fun i => f i + g i) = sumTo n f + sumTo n g := by
  induction n with
  | zero => simp [sumTo]
  | succ n ih => simp only [sumTo, ih]; omega

theorem sumTo_zero (n : Nat) : sumTo n (fun _ => 0) = 0 := by
  induction n with
  | zero => rfl
  | succ n ih => simp [sumTo, ih]

theorem sumTo_smul (n : Nat) (c : Int) (f : Nat → Int) :
    sumTo n (fun i => c * f i) = c * sumTo n f := by
  induction n with
  | zero => simp [sumTo]
  | succ n ih => simp only [sumTo, ih]; grind

theorem sumTo_congr_lt (x : Nat) (f g : Nat → Int) (h : ∀ y, y < x → f y = g y) :
    sumTo x f = sumTo x g := by
  induction x with
  | zero => rfl
  | succ m ih => simp only [sumTo]; rw [ih (fun y hy => h y (by omega)), h m (by omega)]

/-- Changing one summand changes the sum by the difference. -/
theorem sumTo_except (n x : Nat) (hx : x < n) (f g : Nat → Int)
    (h : ∀ y, y ≠ x → f y = g y) : sumTo n f = sumTo n g + f x - g x := by
  induction n with
  | zero => omega
  | succ n ih =>
    simp only [sumTo]
    by_cases hxn : x = n
    · subst hxn
      have : sumTo x f = sumTo x g := sumTo_congr_lt x f g (fun y hy => h y (by omega))
      omega
    · have := ih (by omega)
      rw [this, h n (Ne.symm hxn)]; omega

theorem sumTo_restrict (n k : Nat) (hk : k ≤ n) (f : Nat → Int) (hz : ∀ i, k ≤ i → f i = 0) :
    sumTo n f = sumTo k f := by
  induction n with
  | zero => have : k = 0 := by omega
            subst this; rfl
  | succ n ih =>
    by_cases hkn : k = n + 1
    · subst hkn; rfl
    · simp only [sumTo]; rw [ih (by omega), hz n (by omega)]; omega

theorem dot_vadd (n : Nat) (t a b : Env) : dot n t (vadd a b) = dot n t a + dot n t b := by
  unfold dot vadd
  rw [← sumTo_add]; congr 1; funext i; grind

theorem dot_vzero (n : Nat) (t : Env) : dot n t vzero = 0 := by
  unfold dot vzero; simp [sumTo_zero]

theorem dot_vzero_left (n : Nat) (t : Env) : dot n vzero t = 0 := by
  unfold dot vzero; simp [sumTo_zero]

theorem dot_lin_left (n : Nat) (a b w : Env) (c : Int) :
    dot n (fun i => a i + c * b i) w = dot n a w + c * dot n b w := by
  unfold dot
  rw [← sumTo_smul, ← sumTo_add]; congr 1; funext i; grind

theorem dot_single (n i : Nat) (hi : i < n) (t : Env) (s : Int) :
    dot n t (single i s) = t i * s := by
  unfold dot single
  rw [sumTo_except n i hi _ (fun _ => 0)]
  · simp [sumTo_zero]
  · intro y hy; simp [hy]

theorem dot_upd (n x : Nat) (hx : x < n) (t w : Env) (τ : Int) :
    dot n (upd t x τ) w = dot n t (upd w x 0) + τ * w x := by
  unfold dot upd
  have h1 := sumTo_except n x hx (fun i => (if i = x then τ else t i) * w i)
    (fun i => t i * w i) (by intro y hy; simp [hy])
  have h2 := sumTo_except n x hx (fun i => t i * (if i = x then 0 else w i))
    (fun i => t i * w i) (by intro y hy; simp [hy])
  simp only [ite_true] at h1 h2
  rw [h1, h2]; omega

theorem dot_two (a b : Int) (g : Env) : dot 2 (bind2 a b) g = a * g 0 + b * g 1 := by
  simp [dot, sumTo, bind2]

theorem selSlot_lt (b l n : Nat) (iv : Int) (hl : 0 < l) (hb : b + l ≤ n) :
    selSlot b l iv < n := by
  unfold selSlot; have := Nat.mod_lt iv.toNat hl; omega

/-! ## Expressions -/

namespace Expr

/-- Expression-level transpose: `tan(t) · s = ⟨t, bwd(s)⟩` for every well-formed expression. -/
theorem adj (e : Expr) : ∀ (n : Nat), e.WF n → ∀ (ρ t : Env) (s : Int),
    e.tan ρ t * s = dot n t (e.bwd ρ s) := by
  induction e with
  | const c => intros; simp [tan, bwd, dot_vzero]
  | var i => intro n hw ρ t s; simp only [WF] at hw; simp [tan, bwd, dot_single n i hw]
  | add a b iha ihb =>
    intro n hw ρ t s; simp only [WF] at hw
    simp only [tan, bwd, dot_vadd, ← iha n hw.1, ← ihb n hw.2]; grind
  | sub a b iha ihb =>
    intro n hw ρ t s; simp only [WF] at hw
    simp only [tan, bwd, dot_vadd, ← iha n hw.1, ← ihb n hw.2]; grind
  | mul a b iha ihb =>
    intro n hw ρ t s; simp only [WF] at hw
    simp only [tan, bwd, dot_vadd, ← iha n hw.1, ← ihb n hw.2]; grind
  | neg a iha =>
    intro n hw ρ t s; simp only [WF] at hw
    simp only [tan, bwd, ← iha n hw]; grind
  | detach a _ => intros; simp [tan, bwd, dot_vzero]
  | call f a b ihf iha ihb =>
    intro n hw ρ t s; simp only [WF] at hw
    simp only [tan, bwd, dot_vadd, ← iha n hw.2.1, ← ihb n hw.2.2]
    rw [ihf 2 hw.1, dot_two]
  | sel b l ix _ =>
    intro n hw ρ t s; simp only [WF] at hw
    simp [tan, bwd, dot_single n _ (selSlot_lt b l n _ hw.1 hw.2.1)]
  | cond c a b _ iha ihb =>
    intro n hw ρ t s; simp only [WF] at hw
    simp only [tan, bwd]; split
    · exact iha n hw.2.1 ρ t s
    · exact ihb n hw.2.2 ρ t s

/-- Reverse mode on an expression without run-time indexing yields `s` times the symbolic
gradient. -/
theorem bwd_eq_deriv (e : Expr) (hs : e.NoSel) : ∀ (ρ : Env) (s : Int) (j : Nat),
    e.bwd ρ s j = s * (e.deriv j).eval ρ := by
  induction e with
  | const c => intro ρ s j; simp [bwd, deriv, eval, vzero]
  | var i =>
    intro ρ s j
    by_cases h : i = j
    · subst h; simp [bwd, deriv, eval, single]
    · simp [bwd, deriv, eval, single, h, Ne.symm h]
  | add a b iha ihb =>
    simp only [NoSel] at hs
    intro ρ s j; simp only [bwd, deriv, eval, vadd, iha hs.1, ihb hs.2]; grind
  | sub a b iha ihb =>
    simp only [NoSel] at hs
    intro ρ s j; simp only [bwd, deriv, eval, vadd, iha hs.1, ihb hs.2]; grind
  | mul a b iha ihb =>
    simp only [NoSel] at hs
    intro ρ s j; simp only [bwd, deriv, eval, vadd, iha hs.1, ihb hs.2]; grind
  | neg a iha => simp only [NoSel] at hs; intro ρ s j; simp only [bwd, deriv, eval, iha hs]; grind
  | detach a _ => intro ρ s j; simp [bwd, deriv, eval, vzero]
  | call f a b ihf iha ihb =>
    simp only [NoSel] at hs
    intro ρ s j
    simp only [bwd, deriv, eval, vadd, iha hs.2.1, ihb hs.2.2, ihf hs.1]; grind
  | sel _ _ _ _ => simp [NoSel] at hs
  | cond c a b _ iha ihb =>
    simp only [NoSel] at hs
    intro ρ s j; simp only [bwd, deriv, eval]; split
    · exact iha hs.2.1 ρ s j
    · exact ihb hs.2.2 ρ s j

/-- Forward mode on an expression without run-time indexing yields the symbolic Jacobian row
times the input tangents. -/
theorem tan_eq_deriv (e : Expr) (hs : e.NoSel) : ∀ (n : Nat), e.WF n → ∀ (ρ t : Env),
    e.tan ρ t = sumTo n (fun j => (e.deriv j).eval ρ * t j) := by
  intro n hw ρ t
  have h := adj e n hw ρ t 1
  rw [Int.mul_one, dot] at h
  rw [h]; congr 1; funext j
  rw [bwd_eq_deriv e hs]; grind

/-- Linearity of forward mode in the input tangents. -/
theorem tan_linear (e : Expr) : ∀ (ρ t₁ t₂ : Env) (c : Int),
    e.tan ρ (fun i => t₁ i + c * t₂ i) = e.tan ρ t₁ + c * e.tan ρ t₂ := by
  induction e with
  | const _ => intros; simp [tan]
  | var i => intros; simp [tan]
  | add a b iha ihb => intros; simp only [tan, iha, ihb]; grind
  | sub a b iha ihb => intros; simp only [tan, iha, ihb]; grind
  | mul a b iha ihb => intros; simp only [tan, iha, ihb]; grind
  | neg a iha => intros; simp only [tan, iha]; grind
  | detach _ _ => intros; simp [tan]
  | call f a b ihf iha ihb =>
    intro ρ t₁ t₂ c
    simp only [tan, iha, ihb]
    have : bind2 (a.tan ρ t₁ + c * a.tan ρ t₂) (b.tan ρ t₁ + c * b.tan ρ t₂) =
        fun i => bind2 (a.tan ρ t₁) (b.tan ρ t₁) i + c * bind2 (a.tan ρ t₂) (b.tan ρ t₂) i := by
      funext i; simp only [bind2]; split <;> (try split) <;> grind
    rw [this, ihf]
  | sel _ _ _ _ => intros; simp [tan]
  | cond c a b _ iha ihb => intros; simp only [tan]; split <;> simp [iha, ihb]

/-- Exact first-order expansion: for a polynomial expression, every integer point `ρ`,
direction `t` and step `h`, `e(ρ + h t) = e(ρ) + h · tan + h² · r` for some integer `r`. -/
theorem taylor (e : Expr) (hd : e.Poly) : ∀ (ρ t : Env) (h : Int), ∃ r : Int,
    e.eval (fun i => ρ i + h * t i) = e.eval ρ + h * e.tan ρ t + h * h * r := by
  induction e with
  | const c => intros; exact ⟨0, by simp [eval, tan]⟩
  | var i => intros; exact ⟨0, by simp [eval, tan]⟩
  | add a b iha ihb =>
    intro ρ t h; simp only [Poly] at hd
    obtain ⟨ra, hra⟩ := iha hd.1 ρ t h; obtain ⟨rb, hrb⟩ := ihb hd.2 ρ t h
    exact ⟨ra + rb, by simp only [eval, tan, hra, hrb]; grind⟩
  | sub a b iha ihb =>
    intro ρ t h; simp only [Poly] at hd
    obtain ⟨ra, hra⟩ := iha hd.1 ρ t h; obtain ⟨rb, hrb⟩ := ihb hd.2 ρ t h
    exact ⟨ra - rb, by simp only [eval, tan, hra, hrb]; grind⟩
  | mul a b iha ihb =>
    intro ρ t h; simp only [Poly] at hd
    obtain ⟨ra, hra⟩ := iha hd.1 ρ t h; obtain ⟨rb, hrb⟩ := ihb hd.2 ρ t h
    refine ⟨a.tan ρ t * b.tan ρ t + ra * b.eval ρ + a.eval ρ * rb
        + h * (a.tan ρ t * rb + ra * b.tan ρ t) + h * h * (ra * rb), ?_⟩
    simp only [eval, tan, hra, hrb]; grind
  | neg a iha =>
    intro ρ t h; simp only [Poly] at hd
    obtain ⟨ra, hra⟩ := iha hd ρ t h
    exact ⟨-ra, by simp only [eval, tan, hra]; grind⟩
  | detach _ _ => simp [Poly] at hd
  | call f a b ihf iha ihb =>
    intro ρ t h; simp only [Poly] at hd
    obtain ⟨ra, hra⟩ := iha hd.2.1 ρ t h; obtain ⟨rb, hrb⟩ := ihb hd.2.2 ρ t h
    let p := bind2 (a.eval ρ) (b.eval ρ)
    let t'' := bind2 (a.tan ρ t + h * ra) (b.tan ρ t + h * rb)
    obtain ⟨rf, hrf⟩ := ihf hd.1 p t'' h
    have hp : bind2 (a.eval (fun i => ρ i + h * t i)) (b.eval (fun i => ρ i + h * t i)) =
        fun i => p i + h * t'' i := by
      funext i; simp only [p, t'', bind2, hra, hrb]; split <;> (try split) <;> grind
    have ht : t'' = fun i => bind2 (a.tan ρ t) (b.tan ρ t) i + h * bind2 ra rb i := by
      funext i; simp only [t'', bind2]; split <;> (try split) <;> grind
    refine ⟨rf + f.tan p (bind2 ra rb), ?_⟩
    simp only [eval, tan]
    rw [hp, hrf, ht, tan_linear]
    grind
  | sel _ _ _ _ => simp [Poly] at hd
  | cond _ _ _ _ _ _ => simp [Poly] at hd

/-- The second-order form of `taylor` used for statements: at `ρ + h (t + h R)`. -/
theorem taylor2 (e : Expr) (hd : e.Poly) (ρ t R : Env) (h : Int) : ∃ r : Int,
    e.eval (fun i => ρ i + h * (t i + h * R i)) = e.eval ρ + h * (e.tan ρ t + h * r) := by
  obtain ⟨r, hr⟩ := e.taylor hd ρ (fun i => t i + h * R i) h
  refine ⟨e.tan ρ R + r, ?_⟩
  rw [hr, tan_linear]; grind

end Expr

/-! ## Copy-in and copy-out -/

theorem cin_adj (n m : Nat) (ρ t a : Env) : ∀ (cin : List (Nat × Expr)), Stmt.cinWF n m cin →
    ∀ u, dot m (cinTan cin ρ t u) a = dot n t (cinBwd cin ρ a).1 + dot m u (cinBwd cin ρ a).2 := by
  intro cin
  induction cin with
  | nil => intro _ u; simp [cinTan, cinBwd, dot_vzero]
  | cons p r ih =>
    obtain ⟨j, e⟩ := p
    intro hw u; simp only [Stmt.cinWF] at hw
    simp only [cinTan, cinBwd]
    rw [ih hw.2.2, dot_upd m j hw.1, dot_vadd, ← Expr.adj e n hw.2.1]
    grind

theorem cout_adj (n m : Nat) (u w : Env) : ∀ (cout : List (Nat × Nat)), Stmt.coutWF n m cout →
    ∀ t, dot n (coutExec cout u t) w = dot n t (coutBwd cout w).1 + dot m u (coutBwd cout w).2 := by
  intro cout
  induction cout with
  | nil => intro _ t; simp [coutExec, coutBwd, dot_vzero]
  | cons p r ih =>
    obtain ⟨x, j⟩ := p
    intro hw t; simp only [Stmt.coutWF] at hw
    simp only [coutExec, coutBwd]
    rw [ih hw.2.2, dot_upd n x hw.1, dot_vadd, dot_single m j hw.2.1]
    grind

/-- Perturbation through the copy-in: arguments of polynomial form move by `h (tan + h ·)`. -/
theorem cin_taylor (ρ t R : Env) (h : Int) : ∀ (cin : List (Nat × Expr)), Stmt.cinPoly cin →
    ∀ σ u U : Env, ∃ U' : Env,
      cinExec cin (fun i => ρ i + h * (t i + h * R i)) (fun i => σ i + h * (u i + h * U i)) =
        fun i => cinExec cin ρ σ i + h * (cinTan cin ρ t u i + h * U' i) := by
  intro cin
  induction cin with
  | nil => intro _ σ u U; exact ⟨U, rfl⟩
  | cons p r ih =>
    obtain ⟨j, e⟩ := p
    intro hp σ u U; simp only [Stmt.cinPoly] at hp
    obtain ⟨r1, hr1⟩ := e.taylor2 hp.1 ρ t R h
    have hupd : upd (fun i => σ i + h * (u i + h * U i)) j
          (e.eval (fun i => ρ i + h * (t i + h * R i))) =
        fun i => upd σ j (e.eval ρ) i + h * (upd u j (e.tan ρ t) i + h * upd U j r1 i) := by
      funext i; simp only [upd]; split
      · rw [hr1]
      · rfl
    simp only [cinExec, cinTan]
    rw [hupd]
    exact ih hp.2 _ _ _

theorem cout_lin (h : Int) : ∀ (cout : List (Nat × Nat)) (a b c d e f : Env),
    coutExec cout (fun i => a i + h * (b i + h * c i)) (fun i => d i + h * (e i + h * f i)) =
      fun i => coutExec cout a d i + h * (coutExec cout b e i + h * coutExec cout c f i) := by
  intro cout
  induction cout with
  | nil => intros; rfl
  | cons p r ih =>
    obtain ⟨x, j⟩ := p
    intro a b c d e f
    simp only [coutExec]
    have : upd (fun i => d i + h * (e i + h * f i)) x (a j + h * (b j + h * c j)) =
        fun i => upd d x (a j) i + h * (upd e x (b j) i + h * upd f x (c j) i) := by
      funext i; simp only [upd]; split <;> rfl
    rw [this, ih]

/-! ## Statements -/

namespace Stmt

theorem loopFwd_fst (c : Expr) (step : Env → Env → Env × Env) (ex : Env → Env)
    (hs : ∀ r u, (step r u).1 = ex r) :
    ∀ k ρ t, (loopFwd c step k ρ t).1 = loopExec c ex k ρ := by
  intro k
  induction k with
  | zero => intros; rfl
  | succ k ih =>
    intro ρ t; simp only [loopFwd, loopExec]
    split
    · rw [ih, hs]
    · rfl

/-- (1) The primal part of forward mode is the ordinary result. -/
theorem fwd_fst (s : Stmt) : ∀ ρ t, (s.fwd ρ t).1 = s.exec ρ := by
  induction s with
  | skip => intros; rfl
  | assign x e => intros; rfl
  | assignSel b l ix e => intros; rfl
  | seq a b iha ihb => intro ρ t; simp only [fwd, exec, ihb, iha]
  | ite c a b iha ihb => intro ρ t; simp only [fwd, exec]; split <;> simp [iha, ihb]
  | loop k c s ih => intro ρ t; simp only [fwd, exec]; exact loopFwd_fst c _ _ ih k ρ t
  | call m body cin cout ih => intro ρ t; simp only [fwd, exec, ih]

theorem loop_adjoint (n : Nat) (c : Expr) (step : Env → Env → Env × Env) (ex : Env → Env)
    (bstep : Env → Env → Env)
    (hs : ∀ r u, (step r u).1 = ex r)
    (hadj : ∀ r u w, dot n (step r u).2 w = dot n u (bstep r w)) :
    ∀ k ρ t w, dot n (loopFwd c step k ρ t).2 w = dot n t (loopBwd c ex bstep k ρ w) := by
  intro k
  induction k with
  | zero => intros; rfl
  | succ k ih =>
    intro ρ t w; simp only [loopFwd, loopBwd]
    split
    · rw [ih, hs, hadj]
    · rfl

/-- (3) Reverse mode is the transpose of forward mode, for every well-formed statement: for all
primal inputs `ρ`, input tangents `t` and output adjoints `w`,
`⟨fwd(t), w⟩ = ⟨t, bwd(w)⟩` over the first `n` slots. -/
theorem adjoint (s : Stmt) : ∀ (n : Nat), s.WF n →
    ∀ ρ t w, dot n (s.fwd ρ t).2 w = dot n t (s.bwd ρ w) := by
  induction s with
  | skip => intros; rfl
  | assign x e =>
    intro n hw ρ t w; simp only [WF] at hw
    simp only [fwd, bwd]
    rw [dot_upd n x hw.1, dot_vadd, ← Expr.adj e n hw.2]
  | assignSel b l ix e =>
    intro n hw ρ t w; simp only [WF] at hw
    simp only [fwd, bwd]
    rw [dot_upd n _ (selSlot_lt b l n _ hw.1 hw.2.1), dot_vadd, ← Expr.adj e n hw.2.2.2]
  | seq a b iha ihb =>
    intro n hw ρ t w; simp only [WF] at hw
    simp only [fwd, bwd]
    rw [ihb n hw.2, fwd_fst, iha n hw.1]
  | ite c a b iha ihb =>
    intro n hw ρ t w; simp only [WF] at hw
    simp only [fwd, bwd]; split
    · exact iha n hw.2.1 ρ t w
    · exact ihb n hw.2.2 ρ t w
  | loop k c s ih =>
    intro n hw ρ t w; simp only [WF] at hw
    simp only [fwd, bwd]
    exact loop_adjoint n c _ _ _ (fun r u => fwd_fst s r u) (ih n hw.2) k ρ t w
  | call m body cin cout ih =>
    intro n hw ρ t w; simp only [WF] at hw
    simp only [fwd, bwd]
    rw [cout_adj n m _ w cout hw.2.2, ih m hw.1, cin_adj n m ρ t _ cin hw.2.1,
      dot_vzero_left, dot_vadd]
    grind

/-- (2) Forward mode is linear in the input tangent (on the first `n` slots, the slots a
well-formed program can touch). -/
theorem fwd_linear (s : Stmt) (n : Nat) (hw : s.WF n) (ρ t₁ t₂ : Env) (c : Int) (i : Nat)
    (hi : i < n) :
    (s.fwd ρ (fun j => t₁ j + c * t₂ j)).2 i = (s.fwd ρ t₁).2 i + c * (s.fwd ρ t₂).2 i := by
  have key : ∀ t, (s.fwd ρ t).2 i = dot n t (s.bwd ρ (single i 1)) := by
    intro t; rw [← adjoint s n hw, dot_single n i hi]; grind
  rw [key, key, key, dot_lin_left]

/-- Straight-line polynomial code: the result at `ρ + h (t + h R)` is
`exec ρ + h (fwd + h R')`, i.e. forward mode gives the exact first-order coefficient of every
slot (calls of straight-line polynomial functions included). -/
theorem taylor (s : Stmt) (hs : s.Straight) : ∀ (ρ t R : Env) (h : Int), ∃ R' : Env,
    s.exec (fun i => ρ i + h * (t i + h * R i)) =
      fun i => s.exec ρ i + h * ((s.fwd ρ t).2 i + h * R' i) := by
  induction s with
  | skip => intro ρ t R h; exact ⟨R, rfl⟩
  | assign x e =>
    intro ρ t R h; simp only [Straight] at hs
    obtain ⟨r, hr⟩ := e.taylor2 hs ρ t R h
    refine ⟨upd R x r, ?_⟩
    funext i
    simp only [exec, fwd, upd]
    split
    · rw [hr]
    · rfl
  | assignSel _ _ _ _ => simp [Straight] at hs
  | seq a b iha ihb =>
    intro ρ t R h; simp only [Straight] at hs
    obtain ⟨R1, h1⟩ := iha hs.1 ρ t R h
    obtain ⟨R2, h2⟩ := ihb hs.2 (a.exec ρ) (a.fwd ρ t).2 R1 h
    refine ⟨R2, ?_⟩
    simp only [exec, fwd]
    rw [h1, h2, fwd_fst]
  | ite _ _ _ _ _ => simp [Straight] at hs
  | loop _ _ _ _ => simp [Straight] at hs
  | call m body cin cout ih =>
    intro ρ t R h; simp only [Straight] at hs
    have hz : vzero = fun i => vzero i + h * (vzero i + h * vzero i) := by
      funext i; simp [vzero]
    obtain ⟨U, hU⟩ := cin_taylor ρ t R h cin hs.2 vzero vzero vzero
    rw [← hz] at hU
    obtain ⟨R2, h2⟩ := ih hs.1 (cinExec cin ρ vzero) (cinTan cin ρ t vzero) U h
    refine ⟨coutExec cout R2 R, ?_⟩
    simp only [exec, fwd]
    rw [hU, h2, cout_lin]

end Stmt

/-! ## Functions: the `fwd_diff` / `bwd_diff` interface -/

namespace Fn

/-- (1) `fwd_diff(f)`: the primal part of every output is the ordinary result (:135). -/
theorem fwdDiff_primal (f : Fn) (x t : Env) : (f.fwdDiff x t).1 = f.run x :=
  Stmt.fwd_fst f.body _ _

/-- (2) `fwd_diff(f)` is linear in the input `.d` values. -/
theorem fwdDiff_linear (f : Fn) (n : Nat) (hw : f.body.WF n) (x t₁ t₂ : Env) (c : Int)
    (i : Nat) (hi : i < n) :
    (f.fwdDiff x (fun j => t₁ j + c * t₂ j)).2 i =
      (f.fwdDiff x t₁).2 i + c * (f.fwdDiff x t₂).2 i := by
  unfold fwdDiff
  have : f.entryTan (fun j => t₁ j + c * t₂ j) =
      fun j => f.entryTan t₁ j + c * f.entryTan t₂ j := by
    funext j; simp only [entryTan]; split <;> simp
  rw [this, Stmt.fwd_linear f.body n hw _ _ _ c i hi]

/-- (3) The adjoint identity of the `fwd_diff` / `bwd_diff` interface, for every function, every
choice of parameter directions and `no_diff` parameters, primal arguments `x`, input `.d`
values `t` for `fwd_diff`, and `.d` values `d` and result derivative `dRes` for `bwd_diff`:

  Σ over outputs o of seed(o) · (fwd_diff(f)(x, t)).d(o)
    = Σ over differentiable in/inout parameters i of t(i) · (bwd_diff(f)(x, d, dRes)).d(i)

where the outputs are the return scalars (seed `dRes`) and the differentiable `out` / `inout`
parameters (seed: the `.d` passed to `bwd_diff`). -/
theorem adjoint (f : Fn) (n : Nat) (hw : f.body.WF n) (hk : f.k ≤ n) (x t d dRes : Env) :
    dot n (f.fwdDiff x t).2 (f.seed d dRes) =
      sumTo f.k (fun i => if f.dir i ≠ .out ∧ f.diff i = true
        then t i * f.bwdDiff x d dRes i else 0) := by
  unfold fwdDiff
  rw [Stmt.adjoint f.body n hw, dot, sumTo_restrict n f.k hk]
  · apply sumTo_congr_lt; intro i hi
    simp only [entryTan, bwdDiff]
    by_cases h1 : f.dir i ≠ .out ∧ f.diff i = true
    · simp [hi, h1]
    · have h2 : ¬(i < f.k ∧ f.dir i ≠ .out ∧ f.diff i = true) := fun h => h1 h.2
      simp only [h2, h1, if_false]; simp
  · intro i hi
    have h2 : ¬(i < f.k ∧ f.dir i ≠ .out ∧ f.diff i = true) := fun h => by omega
    simp only [entryTan, h2, if_false]; simp

/-- Jacobian form of the adjoint identity: for a differentiable return scalar `o` (or a
differentiable `out` / `inout` parameter scalar), `bwd_diff` with the unit derivative on `o`
writes into the `.d` of each differentiable `in` / `inout` parameter `i` exactly what `fwd_diff`
with the unit `.d` on `i` gives for `o`. -/
theorem bwdDiff_jacobian (f : Fn) (n : Nat) (hw : f.body.WF n) (hk : f.k ≤ n) (x : Env)
    (o i : Nat) (ho : o < n) (hi : i < f.k) (hid : f.dir i ≠ .out ∧ f.diff i = true)
    (d dRes : Env) (hseed : f.seed d dRes = single o 1) :
    (f.fwdDiff x (single i 1)).2 o = f.bwdDiff x d dRes i := by
  have h := adjoint f n hw hk x (single i 1) d dRes
  rw [hseed, dot_single n o ho] at h
  rw [sumTo_except f.k i hi _ (fun _ => 0), sumTo_zero] at h
  · simp only [single, if_pos hid, ite_true] at h; grind
  · intro y hy; simp [single, hy]

/-- (4a) `bwd_diff`, differentiable `in` parameter: "the initial derivative value of the pair is
ignored as input" (:947). The `.d` written for any differentiable parameter does not depend on
the `.d` values passed for `in` parameters. -/
theorem bwdDiff_in_d_ignored (f : Fn) (p d d' dRes : Env)
    (hd : ∀ i, f.dir i ≠ .inn → d i = d' i) (i : Nat)
    (hi : i < f.k ∧ f.dir i ≠ .out ∧ f.diff i = true) :
    f.bwdDiff p d dRes i = f.bwdDiff p d' dRes i := by
  have : f.seed d dRes = f.seed d' dRes := by
    funext j; simp only [seed]
    split
    · rfl
    · split
      · next h => rw [hd j h.2.1]
      · rfl
  simp only [bwdDiff, if_pos hi, this]

/-- (4b) `bwd_diff`: the primal value of an `out` parameter is not an input (an `out` parameter
becomes `in T.Differential`, :948): the result does not depend on it. -/
theorem bwdDiff_out_primal_unread (f : Fn) (p p' d dRes : Env)
    (hp : ∀ i, i < f.k → f.dir i ≠ .out → p i = p' i) :
    f.bwdDiff p d dRes = f.bwdDiff p' d dRes := by
  have : f.entry p = f.entry p' := by
    funext j; simp only [entry]; split
    · next h => exact hp j h.1 h.2
    · rfl
  funext i; simp only [bwdDiff, this]

/-- (4c) `bwd_diff`: the `.d` of an `out` parameter (passed as `in T.Differential`, :948) and of
a non-differentiable parameter (:952-954) is not written. -/
theorem bwdDiff_keeps_other_d (f : Fn) (p d dRes : Env) (i : Nat)
    (hi : f.dir i = .out ∨ f.diff i = false) : f.bwdDiff p d dRes i = d i := by
  simp only [bwdDiff]
  rw [if_neg]; intro h; rcases hi with hi | hi
  · exact h.2.1 hi
  · rw [hi] at h; exact absurd h.2.2 (by decide)

/-- (4d) `fwd_diff`: an `out` parameter has no input derivative (:918-920), and neither has a
non-differentiable parameter: the result does not depend on the `.d` passed for them. -/
theorem fwdDiff_tangent_unread (f : Fn) (x t t' : Env)
    (ht : ∀ i, i < f.k → f.dir i ≠ .out → f.diff i = true → t i = t' i) :
    f.fwdDiff x t = f.fwdDiff x t' := by
  have : f.entryTan t = f.entryTan t' := by
    funext j; simp only [entryTan]; split
    · next h => exact ht j h.1 h.2.1 h.2.2
    · rfl
  simp only [fwdDiff, this]

/-- (4e) `bwd_diff`, `inout` parameter: the `.d` passed in is the derivative of the parameter's
final value (:949). In the identity function on one `inout` parameter, `bwd_diff` returns the
passed `.d` unchanged; in `x = 2 * x` it doubles it. (The general statement is `adjoint`, whose
seed reads `d` exactly at the differentiable `out` / `inout` parameters.) -/
theorem bwdDiff_inout_reads_d (c : Int) (p d dRes : Env) :
    let f : Fn := { k := 1, dir := fun _ => .inout, diff := fun _ => true,
                    retSlot := fun _ => false, retDiff := fun _ => false,
                    body := .assign 0 (.mul (.const c) (.var 0)) }
    f.bwdDiff p d dRes 0 = c * d 0 := by
  simp [bwdDiff, Stmt.bwd, Expr.bwd, seed, entry, vadd, upd, single, vzero, Expr.eval]

/-- `fwd_diff(f)` is the derivative of `f`: for straight-line polynomial `f` (calls of such
functions included), every input `x`, direction `v` and integer step `h`,
`f(x + h v) = f(x) + h · fwd_diff(f)(x, v).d + h² r` on every slot, when every parameter that is
not `out` is differentiable (so every input moves with its tangent). -/
theorem fwdDiff_taylor (f : Fn) (hs : f.body.Straight)
    (hd : ∀ i, i < f.k → f.dir i ≠ .out → f.diff i = true) (x v : Env) (h : Int) :
    ∃ R : Env, f.run (fun i => x i + h * v i) =
      fun i => f.run x i + h * ((f.fwdDiff x v).2 i + h * R i) := by
  have he : f.entry (fun i => x i + h * v i) =
      fun i => f.entry x i + h * (f.entryTan v i + h * vzero i) := by
    funext i; simp only [entry, entryTan, vzero]
    by_cases c : i < f.k ∧ f.dir i ≠ .out
    · have c2 : i < f.k ∧ f.dir i ≠ .out ∧ f.diff i = true := ⟨c.1, c.2, hd i c.1 c.2⟩
      rw [if_pos c, if_pos c, if_pos c2]; simp
    · have c2 : ¬(i < f.k ∧ f.dir i ≠ .out ∧ f.diff i = true) := fun h => c ⟨h.1, h.2.1⟩
      simp only [c, c2, if_false]; simp
  obtain ⟨R, hR⟩ := f.body.taylor hs (f.entry x) (f.entryTan v) vzero h
  exact ⟨R, by simp only [run, fwdDiff]; rw [he, hR]⟩

end Fn

end Slang.Diff

import Slang.DiffFlow.Core
/-
# Theorems about the control-flow differentiation model

* `rexec_primal`, `fexec_primal`: the reverse sweep's forward pass and forward mode compute
  exactly the ordinary meaning (same termination, same signal, same final state).
* `adjoint`: for every well-formed program and every run that terminates, the reverse sweep
  is the transpose of forward mode: `w · fwd(t) = bwd(w) · t`, and the backward sweep restores
  the initial state from the recorded overwritten values.
* `path_fwd`: the forward derivative of a program equals the forward derivative of the
  straight-line program of the path its primal run took (`pathProg`), and `pathProg` is
  straight-line: loops and branches are differentiated along the path taken.
* `maxIters_*`: what `[MaxIters(m)]` gives when the count is below, equal to or above `m`.
-/
namespace Slang.DiffFlow

/-! ## Sums and dot products -/

theorem sumTo_add (n : Nat) (f g : Nat → Int) :
    sumTo n (fun k => f k + g k) = sumTo n f + sumTo n g := by
  induction n with
  | zero => simp [sumTo]
  | succ n ih => simp only [sumTo, ih]; omega

theorem sumTo_zero (n : Nat) : sumTo n (fun _ => 0) = 0 := by
  induction n with
  | zero => rfl
  | succ n ih => simp [sumTo, ih]

theorem sumTo_congr (n : Nat) (f g : Nat → Int) (h : ∀ k, k < n → f k = g k) :
    sumTo n f = sumTo n g := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp only [sumTo]
    rw [ih (fun k hk => h k (by omega)), h n (by omega)]

theorem sumTo_single (n x : Nat) (hx : x < n) (c : Int) :
    sumTo n (fun k => if k = x then c else 0) = c := by
  induction n with
  | zero => omega
  | succ n ih =>
    simp only [sumTo]
    by_cases h : x = n
    · subst h
      have : sumTo x (fun k => if k = x then c else 0) = 0 := by
        rw [sumTo_congr x _ (fun _ => 0) (fun k hk => by simp; omega)]
        exact sumTo_zero x
      simp [this]
    · rw [ih (by omega)]; simp [Ne.symm h]

theorem dot_vadd (N : Nat) (u v t : Env) : dot N (vadd u v) t = dot N u t + dot N v t := by
  unfold dot vadd
  rw [← sumTo_add]
  congr 1; funext k; exact Int.add_mul _ _ _

theorem dot_vzero (N : Nat) (t : Env) : dot N vzero t = 0 := by
  unfold dot vzero; simp [sumTo_zero]

theorem dot_single (N x : Nat) (hx : x < N) (s : Int) (t : Env) :
    dot N (single x s) t = s * t x := by
  unfold dot single
  have : (fun k => (if k = x then s else 0) * t k) = (fun k => if k = x then s * t x else 0) := by
    funext k; by_cases h : k = x <;> simp [h]
  rw [this, sumTo_single N x hx]

/-- Moving an update of the tangent at slot `x` across the dot product. -/
theorem dot_upd (N x : Nat) (hx : x < N) (w t : Env) (τ : Int) :
    dot N w (upd t x τ) = dot N (upd w x 0) t + w x * τ := by
  unfold dot upd
  have : (fun k => w k * (if k = x then τ else t k)) =
      (fun k => (if k = x then 0 else w k) * t k + (if k = x then w x * τ else 0)) := by
    funext k; by_cases h : k = x <;> simp [h]
  rw [this, sumTo_add, sumTo_single N x hx]

/-! ## Expressions -/

theorem clampIdx_lt (l : Nat) (hl : 0 < l) (v : Int) : clampIdx l v < l := by
  unfold clampIdx; split <;> omega

/-- The reverse mode of an expression is the transpose of its forward mode. -/
theorem RExpr.tan_bwd (N : Nat) (st : St) (t : Env) :
    ∀ (e : RExpr), e.WF N → ∀ s, e.tan st t * s = dot N (e.bwd st s) t := by
  intro e
  induction e with
  | lit c => intro _ s; simp [RExpr.tan, RExpr.bwd, dot_vzero]
  | var x => intro h s; simp only [RExpr.tan, RExpr.bwd, RExpr.WF] at *; rw [dot_single N x h]; exact Int.mul_comm _ _
  | arr b l ix =>
    intro h s; simp only [RExpr.tan, RExpr.bwd, RExpr.WF] at *
    have := clampIdx_lt l h.1 (ix.eval st.i)
    rw [dot_single N _ (by omega)]; exact Int.mul_comm _ _
  | ofInt e => intro _ s; simp [RExpr.tan, RExpr.bwd, dot_vzero]
  | add a b iha ihb =>
    intro h s; simp only [RExpr.tan, RExpr.bwd, RExpr.WF] at *
    rw [dot_vadd, ← iha h.1, ← ihb h.2]; exact Int.add_mul _ _ _
  | sub a b iha ihb =>
    intro h s; simp only [RExpr.tan, RExpr.bwd, RExpr.WF] at *
    rw [dot_vadd, ← iha h.1, ← ihb h.2]; grind
  | mul a b iha ihb =>
    intro h s; simp only [RExpr.tan, RExpr.bwd, RExpr.WF] at *
    rw [dot_vadd, ← iha h.1, ← ihb h.2]; grind
  | neg a iha =>
    intro h s; simp only [RExpr.tan, RExpr.bwd, RExpr.WF] at *
    rw [← iha h]; grind

/-! ## The primal parts agree -/

def proj2 (p : Sig × St × α) : Sig × St := (p.1, p.2.1)

theorem rexec_primal : ∀ (n : Nat) (s : Stmt) (st : St),
    (rexec n s st).map proj2 = exec n s st := by
  intro n
  induction n with
  | zero => intro s st; cases s <;> rfl
  | succ n ih =>
    intro s st
    cases s with
    | seq a b =>
      simp only [rexec, exec]; rw [← ih a st]
      rcases rexec n a st with _ | ⟨sg, st1, ta⟩
      · rfl
      · cases sg <;> simp [proj2]
        rw [← ih b st1]; rcases rexec n b st1 with _ | ⟨sg2, st2, tb⟩ <;> rfl
    | ite c a b =>
      simp only [rexec, exec]; split
      · rw [← ih a st]; rcases rexec n a st with _ | ⟨sg, st1, ta⟩ <;> rfl
      · rw [← ih b st]; rcases rexec n b st with _ | ⟨sg, st1, ta⟩ <;> rfl
    | loop m c b k =>
      simp only [rexec, exec]; split
      · rw [← ih b st]; rcases rexec n b st with _ | ⟨sg, st1, tb⟩
        · rfl
        · cases sg <;> simp [proj2]
          all_goals
            rw [← ih k st1]; rcases rexec n k st1 with _ | ⟨sg2, st2, tk⟩
            · rfl
            · simp only [Option.map, proj2]; rw [← ih _ st2]; rcases rexec n _ st2 with _ | ⟨sg3, st3, tr⟩ <;> rfl
      · rfl
    | blk b =>
      simp only [rexec, exec]; rw [← ih b st]
      rcases rexec n b st with _ | ⟨sg, st1, tb⟩
      · rfl
      · cases sg <;> rfl
    | call b =>
      simp only [rexec, exec]; rw [← ih b st]
      rcases rexec n b st with _ | ⟨sg, st1, tb⟩ <;> rfl
    | _ => rfl

theorem fexec_primal : ∀ (n : Nat) (s : Stmt) (st : St) (t : Env),
    (fexec n s st t).map proj2 = exec n s st := by
  intro n
  induction n with
  | zero => intro s st t; cases s <;> rfl
  | succ n ih =>
    intro s st t
    cases s with
    | seq a b =>
      simp only [fexec, exec]; rw [← ih a st t]
      rcases fexec n a st t with _ | ⟨sg, st1, t1⟩
      · rfl
      · cases sg <;> simp [proj2]
        rw [← ih b st1 t1]
    | ite c a b =>
      simp only [fexec, exec]; split
      · rw [← ih a st t]
      · rw [← ih b st t]
    | loop m c b k =>
      simp only [fexec, exec]; split
      · rw [← ih b st t]; rcases fexec n b st t with _ | ⟨sg, st1, t1⟩
        · rfl
        · cases sg <;> simp [proj2]
          all_goals
            rw [← ih k st1 t1]; rcases fexec n k st1 t1 with _ | ⟨sg2, st2, t2⟩
            · rfl
            · simp only [Option.map, proj2]; exact ih _ st2 t2
      · rfl
    | blk b =>
      simp only [fexec, exec]; rw [← ih b st t]
      rcases fexec n b st t with _ | ⟨sg, st1, t1⟩
      · rfl
      · cases sg <;> rfl
    | call b =>
      simp only [fexec, exec]; rw [← ih b st t]
      rcases fexec n b st t with _ | ⟨sg, st1, t1⟩ <;> rfl
    | _ => rfl

/-! ## The adjoint identity and the path theorem -/

theorem pathProg_leaf (s : Stmt) : pathProg s .leaf = .skip := by cases s <;> rfl
theorem bwd_leaf (s : Stmt) (st : St) (w : Env) : bwd s .leaf st w = (st, w) := by
  cases s <;> rfl

theorem setR_restore (st : St) (x : Nat) (v : Int) : (st.setR x v).setR x (st.r x) = st := by
  cases st; simp only [St.setR]; congr 1; funext y; by_cases hy : y = x <;> simp [upd, hy]
theorem setI_restore (st : St) (k : Nat) (v : Int) : (st.setI k v).setI k (st.i k) = st := by
  cases st; simp only [St.setI]; congr 1; funext y; by_cases hy : y = k <;> simp [upd, hy]

/-- The conclusion of the main theorem for one terminated reverse-sweep run. -/
def Good (N : Nat) (n : Nat) (s : Stmt) (st : St) (sg : Sig) (st' : St) (tp : Tape) : Prop :=
  ∀ t, ∃ t', fexec n s st t = some (sg, st', t') ∧ slfwd (pathProg s tp) st t = (st', t') ∧
    ∀ w, (bwd s tp st' w).1 = st ∧ dot N w t' = dot N (bwd s tp st' w).2 t

theorem good_assign (N : Nat) (st : St) (x : Nat) (hx : x < N) (e : RExpr) (he : e.WF N)
    (t w : Env) :
    ((st.setR x (e.eval st)).setR x (st.r x), vadd (upd w x 0) (e.bwd ((st.setR x (e.eval st)).setR x (st.r x)) (w x))).1 = st ∧
    dot N w (upd t x (e.tan st t)) =
      dot N (vadd (upd w x 0) (e.bwd ((st.setR x (e.eval st)).setR x (st.r x)) (w x))) t := by
  rw [setR_restore]
  refine ⟨rfl, ?_⟩
  rw [dot_upd N x hx, dot_vadd, ← RExpr.tan_bwd N st t e he, Int.mul_comm]

/-- Main theorem. For every well-formed program and every run of the reverse sweep's forward
pass that terminates: forward mode terminates with the same signal and state; its tangent is
the forward derivative of the straight-line path the run took; the backward sweep restores the
initial state; and the backward sweep is the transpose of forward mode
(`w · fwd(t) = bwd(w) · t` for all tangents `t` and output adjoints `w`). -/
theorem main (N : Nat) : ∀ (n : Nat) (s : Stmt) (st : St) (sg : Sig) (st' : St) (tp : Tape),
    s.WF N → rexec n s st = some (sg, st', tp) → Good N n s st sg st' tp := by
  intro n
  induction n with
  | zero => intro s st sg st' tp _ h; cases s <;> simp [rexec] at h
  | succ n ih =>
    intro s st sg st' tp hw h t
    cases s with
    | skip =>
      simp [rexec] at h; obtain ⟨rfl, rfl, rfl⟩ := h
      exact ⟨t, rfl, rfl, fun w => ⟨by simp [bwd_leaf], by simp [bwd_leaf]⟩⟩
    | brk =>
      simp [rexec] at h; obtain ⟨rfl, rfl, rfl⟩ := h
      exact ⟨t, rfl, rfl, fun w => ⟨by simp [bwd_leaf], by simp [bwd_leaf]⟩⟩
    | cont =>
      simp [rexec] at h; obtain ⟨rfl, rfl, rfl⟩ := h
      exact ⟨t, rfl, rfl, fun w => ⟨by simp [bwd_leaf], by simp [bwd_leaf]⟩⟩
    | ret =>
      simp [rexec] at h; obtain ⟨rfl, rfl, rfl⟩ := h
      exact ⟨t, rfl, rfl, fun w => ⟨by simp [bwd_leaf], by simp [bwd_leaf]⟩⟩
    | rset x e =>
      simp [rexec] at h; obtain ⟨rfl, rfl, rfl⟩ := h
      simp only [Stmt.WF] at hw
      exact ⟨_, rfl, rfl, fun w => good_assign N st x hw.1 e hw.2 t w⟩
    | aset b l ix e =>
      simp [rexec] at h; obtain ⟨rfl, rfl, rfl⟩ := h
      simp only [Stmt.WF] at hw
      have hx : asetSlot st b l ix < N := by
        have := clampIdx_lt l hw.1 (ix.eval st.i); unfold asetSlot; omega
      exact ⟨_, rfl, rfl, fun w => good_assign N st _ hx e hw.2.2 t w⟩
    | iset k e =>
      simp [rexec] at h; obtain ⟨rfl, rfl, rfl⟩ := h
      exact ⟨t, rfl, rfl, fun w => ⟨by simp [bwd, setI_restore], rfl⟩⟩
    | seq a b =>
      simp only [Stmt.WF] at hw
      simp only [rexec] at h
      rcases ha : rexec n a st with _ | ⟨sga, st1, ta⟩
      · simp [ha] at h
      · obtain ⟨t1, fa, pa, ba⟩ := ih a st sga st1 ta hw.1 ha t
        cases sga with
        | norm =>
          rcases hb : rexec n b st1 with _ | ⟨sgb, st2, tb⟩
          · simp [ha, hb] at h
          · simp [ha, hb] at h; obtain ⟨rfl, rfl, rfl⟩ := h
            obtain ⟨t2, fb, pb, bb⟩ := ih b st1 _ _ tb hw.2 hb t1
            refine ⟨t2, by simp [fexec, fa, fb], by simp [pathProg, slfwd, pa, pb], fun w => ?_⟩
            obtain ⟨bb1, bb2⟩ := bb w
            obtain ⟨ba1, ba2⟩ := ba (bwd b tb st2 w).2
            simp only [bwd]
            rw [bb1]
            exact ⟨ba1, bb2.trans ba2⟩
        | brk | cont | ret =>
          simp [ha] at h; obtain ⟨rfl, rfl, rfl⟩ := h
          refine ⟨t1, by simp [fexec, fa], by simp [pathProg, slfwd, pa, pathProg_leaf], fun w => ?_⟩
          simp only [bwd, bwd_leaf]; exact ba w
    | ite c a b =>
      simp only [Stmt.WF] at hw
      simp only [rexec] at h
      split at h
      · rename_i hc
        rcases ha : rexec n a st with _ | ⟨sga, st1, ta⟩
        · simp [ha] at h
        · simp [ha] at h; obtain ⟨rfl, rfl, rfl⟩ := h
          obtain ⟨t1, fa, pa, ba⟩ := ih a st sga st1 ta hw.1 ha t
          exact ⟨t1, by simp [fexec, hc, fa], by simp [pathProg, pa], fun w => by simp only [bwd, ite_true]; exact ba w⟩
      · rename_i hc
        rcases ha : rexec n b st with _ | ⟨sga, st1, ta⟩
        · simp [ha] at h
        · simp [ha] at h; obtain ⟨rfl, rfl, rfl⟩ := h
          obtain ⟨t1, fa, pa, ba⟩ := ih b st sga st1 ta hw.2 ha t
          exact ⟨t1, by simp [fexec, hc, fa], by simp [pathProg, pa], fun w => by simp only [bwd]; exact ba w⟩
    | loop m c b k =>
      have hw' := hw
      simp only [Stmt.WF] at hw
      simp only [rexec] at h
      split at h
      · rename_i hc
        rcases hb : rexec n b st with _ | ⟨sgb, st1, tb⟩
        · simp [hb] at h
        · obtain ⟨t1, fb, pb, bb⟩ := ih b st sgb st1 tb hw.1 hb t
          have cont_case : (sgb = .norm ∨ sgb = .cont) → Good N (n+1) (.loop m c b k) st sg st' tp := by
            intro hs t0
            rcases hk : rexec n k st1 with _ | ⟨sgk, st2, tk⟩
            · rcases hs with rfl | rfl <;> simp [hb, hk] at h
            · rcases hr : rexec n (.loop m c b k) st2 with _ | ⟨sgr, st3, tr⟩
              · rcases hs with rfl | rfl <;> simp [hb, hk, hr] at h
              · have h' : sgr = sg ∧ st3 = st' ∧ Tape.br true (.pair tb (.pair tk tr)) = tp := by
                  rcases hs with rfl | rfl <;> simpa [hb, hk, hr] using h
                obtain ⟨rfl, rfl, rfl⟩ := h'
                obtain ⟨u1, fb', pb', bb'⟩ := ih b st _ st1 tb hw.1 hb t0
                obtain ⟨u2, fk, pk, bk⟩ := ih k st1 _ _ tk hw.2 hk u1
                obtain ⟨u3, fr, pr, br⟩ := ih (.loop m c b k) st2 _ _ tr hw' hr u2
                refine ⟨u3, ?_, ?_, fun w => ?_⟩
                · rcases hs with rfl | rfl <;> simp [fexec, hc, fb', fk, fr]
                · simp [pathProg, slfwd, pb', pk, pr]
                · obtain ⟨r1, r2⟩ := br w
                  obtain ⟨k1, k2⟩ := bk (bwd (.loop m c b k) tr st3 w).2
                  obtain ⟨b1, b2⟩ := bb' (bwd k tk st2 (bwd (.loop m c b k) tr st3 w).2).2
                  simp only [bwd]; rw [r1, k1]
                  exact ⟨b1, r2.trans (k2.trans b2)⟩
          cases sgb with
          | brk =>
            simp [hb] at h; obtain ⟨rfl, rfl, rfl⟩ := h
            exact ⟨t1, by simp [fexec, hc, fb], by simp [pathProg, pb], fun w => by simp only [bwd]; exact bb w⟩
          | ret =>
            simp [hb] at h; obtain ⟨rfl, rfl, rfl⟩ := h
            exact ⟨t1, by simp [fexec, hc, fb], by simp [pathProg, pb], fun w => by simp only [bwd]; exact bb w⟩
          | norm => exact cont_case (Or.inl rfl) t
          | cont => exact cont_case (Or.inr rfl) t
      · rename_i hc
        simp at h; obtain ⟨rfl, rfl, rfl⟩ := h
        exact ⟨t, by simp [fexec, hc], by simp [pathProg, slfwd], fun w => ⟨by simp [bwd], by simp [bwd]⟩⟩
    | blk b =>
      simp only [Stmt.WF] at hw
      simp only [rexec] at h
      rcases hb : rexec n b st with _ | ⟨sgb, st1, tb⟩
      · simp [hb] at h
      · obtain ⟨t1, fb, pb, bb⟩ := ih b st sgb st1 tb hw hb t
        cases sgb
        all_goals
          simp [hb] at h; obtain ⟨rfl, rfl, rfl⟩ := h
          exact ⟨t1, by simp [fexec, fb], by simp [pathProg, pb], fun w => by simp only [bwd]; exact bb w⟩
    | call b =>
      simp only [Stmt.WF] at hw
      simp only [rexec] at h
      rcases hb : rexec n b st with _ | ⟨sgb, st1, tb⟩
      · simp [hb] at h
      · obtain ⟨t1, fb, pb, bb⟩ := ih b st sgb st1 tb hw hb t
        simp [hb] at h; obtain ⟨rfl, rfl, rfl⟩ := h
        exact ⟨t1, by simp [fexec, fb], by simp [pathProg, pb], fun w => by simp only [bwd]; exact bb w⟩

/-! ## Corollaries -/

/-- The adjoint identity: for every well-formed program whose run terminates, forward mode
with tangent `t` and reverse mode with output adjoint `w` satisfy `w · fwd(t) = rev(w) · t`. -/
theorem adjoint (N n : Nat) (s : Stmt) (hw : s.WF N) (st st' : St) (sg : Sig)
    (hrun : exec n s st = some (sg, st')) (t w : Env) :
    ∃ t' a, fexec n s st t = some (sg, st', t') ∧ rev n s st w = some (sg, st', a) ∧
      dot N w t' = dot N a t := by
  have hr := rexec_primal n s st
  rw [hrun] at hr
  rcases h : rexec n s st with _ | ⟨sg1, st1, tp⟩
  · simp [h] at hr
  · simp [h, proj2] at hr; obtain ⟨rfl, rfl⟩ := hr
    obtain ⟨t', hf, -, hb⟩ := main N n s st sg1 st1 tp hw h t
    exact ⟨t', _, hf, by simp [rev, h], (hb w).2⟩

/-- The three meanings terminate together. -/
theorem terminates_iff (n : Nat) (s : Stmt) (st : St) (t : Env) :
    (exec n s st).isSome = (rexec n s st).isSome ∧ (exec n s st).isSome = (fexec n s st t).isSome := by
  constructor
  · rw [← rexec_primal n s st]; simp
  · rw [← fexec_primal n s st t]; simp

/-- The derivative of a loop or a branch is the derivative of the path the primal run took:
forward mode of the program equals forward mode of the straight-line program `pathProg s tp`
of that run (loops unrolled to the iterations that ran, branches replaced by the arm taken,
nothing after an early exit). -/
theorem path_fwd (N n : Nat) (s : Stmt) (hw : s.WF N) (st st' : St) (sg : Sig) (tp : Tape)
    (h : rexec n s st = some (sg, st', tp)) (t t' : Env)
    (hf : fexec n s st t = some (sg, st', t')) :
    slfwd (pathProg s tp) st t = (st', t') := by
  obtain ⟨t'', hf', hp, -⟩ := main N n s st sg st' tp hw h t
  rw [hf] at hf'; cases hf'; exact hp

theorem pathProg_straight : ∀ (tp : Tape) (s : Stmt), (pathProg s tp).straight := by
  intro tp
  induction tp with
  | leaf => intro s; rw [pathProg_leaf]; trivial
  | asg x old => intro s; cases s <;> simp [pathProg, Stmt.straight]
  | iasg k old => intro s; cases s <;> simp [pathProg, Stmt.straight]
  | pair a b iha ihb =>
    intro s
    cases s with
    | seq x y => exact ⟨iha x, ihb y⟩
    | blk x => cases b <;> simp [pathProg, Stmt.straight, iha]
    | call x => cases b <;> simp [pathProg, Stmt.straight, iha]
    | _ => simp [pathProg, Stmt.straight]
  | br c tb ih =>
    intro s
    cases s with
    | ite cc x y => cases c <;> simp [pathProg, ih]
    | loop m cc x y =>
      cases c with
      | false => simp [pathProg, Stmt.straight]
      | true =>
        cases tb with
        | pair u v =>
          cases v with
          | leaf => simp only [pathProg]; exact (by
              have := ih (.seq x .skip); simpa [pathProg, Stmt.straight, pathProg_leaf] using this)
          | pair p q =>
            have := ih (.seq x (.seq y (.loop m cc x y)))
            simp only [pathProg]
            simpa [pathProg, Stmt.straight] using this
          | _ => simp only [pathProg, Stmt.straight]
        | _ => simp [pathProg, Stmt.straight]
    | _ => simp [pathProg, Stmt.straight]

/-! ## `[MaxIters(m)]` -/

/-- The ordinary meaning ignores `[MaxIters]`. -/
theorem exec_maxIters (m m' : Option Nat) (c : Cond) (b k : Stmt) :
    ∀ n st, exec n (.loop m c b k) st = exec n (.loop m' c b k) st := by
  intro n
  induction n with
  | zero => intro st; rfl
  | succ n ih =>
    intro st
    simp only [exec]
    split
    · rcases exec n b st with _ | ⟨sg, st1⟩
      · rfl
      · cases sg <;> simp only [] <;>
          (rcases exec n k st1 with _ | ⟨sg2, st2⟩ <;> simp only [ih])
    · rfl

/-- Forward mode ignores `[MaxIters]`. -/
theorem fexec_maxIters (m m' : Option Nat) (c : Cond) (b k : Stmt) :
    ∀ n st t, fexec n (.loop m c b k) st t = fexec n (.loop m' c b k) st t := by
  intro n
  induction n with
  | zero => intro st t; rfl
  | succ n ih =>
    intro st t
    simp only [fexec]
    split
    · rcases fexec n b st t with _ | ⟨sg, st1, t1⟩
      · rfl
      · cases sg <;> simp only [] <;>
          (rcases fexec n k st1 t1 with _ | ⟨sg2, st2, t2⟩ <;> simp only [ih])
    · rfl

/-- Count below or equal to the bound everywhere: reverse mode with `[MaxIters]` is reverse
mode without it, so the adjoint identity holds for it. -/
theorem maxIters_within (N n : Nat) (s : Stmt) (hw : s.WF N) (st st' : St) (sg : Sig)
    (tp : Tape) (h : rexec n s st = some (sg, st', tp)) (hok : itersOK s tp = true) (t w : Env) :
    ∃ t' a, fexec n s st t = some (sg, st', t') ∧ revM n s st w = .ok sg st' a ∧
      dot N w t' = dot N a t := by
  obtain ⟨t', hf, -, hb⟩ := main N n s st sg st' tp hw h t
  exact ⟨t', _, hf, by simp [revM, h, hok], (hb w).2⟩

/-- The tape of a loop run records its iteration count; a top-level loop whose count is
above its bound makes reverse mode undefined. -/
theorem maxIters_above (n : Nat) (mm : Nat) (c : Cond) (b k : Stmt) (st st' : St) (sg : Sig)
    (tp : Tape) (h : rexec n (.loop (some mm) c b k) st = some (sg, st', tp))
    (hcount : mm < loopCount tp) (w : Env) :
    revM n (.loop (some mm) c b k) st w = .ub := by
  have hnot : itersOK (.loop (some mm) c b k) tp = false := by
    match tp, hcount with
    | .br true (.pair tb (.pair tk tr)), hc => simp [itersOK]; omega
    | .br true (.pair tb .leaf), hc => simp [loopCount] at hc; simp [itersOK]; omega
    | .br true .leaf, hc => simp [loopCount] at hc; simp [itersOK]; omega
    | .br true (.asg _ _), hc => simp [loopCount] at hc; simp [itersOK]; omega
    | .br true (.iasg _ _), hc => simp [loopCount] at hc; simp [itersOK]; omega
    | .br true (.br _ _), hc => simp [loopCount] at hc; simp [itersOK]; omega
    | .br true (.pair tb (.asg _ _)), hc => simp [loopCount] at hc; simp [itersOK]; omega
    | .br true (.pair tb (.iasg _ _)), hc => simp [loopCount] at hc; simp [itersOK]; omega
    | .br true (.pair tb (.br _ _)), hc => simp [loopCount] at hc; simp [itersOK]; omega
    | .br false _, hc => simp [loopCount] at hc
    | .leaf, hc => simp [loopCount] at hc
    | .asg _ _, hc => simp [loopCount] at hc
    | .iasg _ _, hc => simp [loopCount] at hc
    | .pair _ _, hc => simp [loopCount] at hc
  simp [revM, h, hnot]

/-- `loopCount` of a loop's tape is the number of times the loop body started. -/
def bodyRuns : Nat → Stmt → St → Option Nat
  | 0, _, _ => none
  | n + 1, .loop m c b k, st =>
    if c.eval st then
      match exec n b st with
      | none => none
      | some (.brk, _) => some 1
      | some (.ret, _) => some 1
      | some (_, st1) =>
        match exec n k st1 with
        | none => none
        | some (_, st2) => (bodyRuns n (.loop m c b k) st2).map (· + 1)
    else some 0
  | _ + 1, _, _ => none

theorem loopCount_eq (m : Option Nat) (c : Cond) (b k : Stmt) :
    ∀ n st sg st' tp, rexec n (.loop m c b k) st = some (sg, st', tp) →
      bodyRuns n (.loop m c b k) st = some (loopCount tp) := by
  intro n
  induction n with
  | zero => intro st sg st' tp h; simp [rexec] at h
  | succ n ih =>
    intro st sg st' tp h
    simp only [rexec] at h
    simp only [bodyRuns]
    split at h
    · rename_i hc
      simp only [hc, ite_true]
      have hb := rexec_primal n b st
      rcases hr : rexec n b st with _ | ⟨sgb, st1, tb⟩
      · simp [hr] at h
      · rw [hr] at hb; simp [proj2] at hb; rw [← hb]
        cases sgb with
        | brk => simp [hr] at h; obtain ⟨-, -, rfl⟩ := h; simp [loopCount]
        | ret => simp [hr] at h; obtain ⟨-, -, rfl⟩ := h; simp [loopCount]
        | norm | cont =>
          have hk := rexec_primal n k st1
          rcases hkk : rexec n k st1 with _ | ⟨sgk, st2, tk⟩
          · simp [hr, hkk] at h
          · rw [hkk] at hk; simp [proj2] at hk; simp only []; rw [← hk]
            rcases hl : rexec n (.loop m c b k) st2 with _ | ⟨sgl, st3, tr⟩
            · simp [hr, hkk, hl] at h
            · simp [hr, hkk, hl] at h; obtain ⟨-, -, rfl⟩ := h
              simp [ih st2 sgl st3 tr hl, loopCount]
    · rename_i hc
      simp at h; obtain ⟨-, -, rfl⟩ := h
      simp [hc, loopCount]

end Slang.DiffFlow

import Slang.Float.IEEE

/-
Theorems about the rewrites that Slang's peephole pass applies to floating-point operations
(`source/slang/ir-passes/slang-ir-peephole.cpp:233-363`, `tryOptimizeArithmeticInst`), for
every bit pattern of every well-formed format (`Fmt.WF`: at least two exponent bits and one
fraction bit, which covers binary16, binary32 and binary64).

The sound rewrites are proved here. The unsound ones are refuted by concrete counterexamples in
`Slang.Float.Counter`.
-/
namespace Slang.Float

variable {f : Fmt}

theorem two_pow_pos' (n : Nat) : 0 < 2 ^ n := Nat.pos_of_ne_zero (by simp)

/-- A bit pattern is the packing of its own fields. -/
theorem pack_fields {x : Nat} (hx : x < 2 ^ f.width) :
    pack f (sgn f x) (bexp f x) (frac f x) = x := by
  unfold pack sgn bexp frac
  have hw : 2 ^ f.width = 2 ^ (f.e + f.m) * 2 := by
    unfold Fmt.width; rw [Nat.pow_succ]
  have hd : x / 2 ^ (f.e + f.m) < 2 := by
    rw [Nat.div_lt_iff_lt_mul (two_pow_pos' _)]; rw [Nat.mul_comm]; omega
  have h1 := Nat.div_add_mod x (2 ^ (f.e + f.m))
  have hpow : 2 ^ (f.e + f.m) = 2 ^ f.m * 2 ^ f.e := by rw [Nat.add_comm, Nat.pow_add]
  have h2 : x % 2 ^ (f.e + f.m) = x % 2 ^ f.m + 2 ^ f.m * (x / 2 ^ f.m % 2 ^ f.e) := by
    rw [hpow, Nat.mod_mul]
  have hmod : x / 2 ^ (f.e + f.m) % 2 = x / 2 ^ (f.e + f.m) := Nat.mod_eq_of_lt hd
  rw [hmod]
  generalize x / 2 ^ (f.e + f.m) = c at *
  generalize hP : 2 ^ (f.e + f.m) = P at *
  rw [Nat.mul_comm (x / 2 ^ f.m % 2 ^ f.e)]
  have : c = 0 ∨ c = 1 := by omega
  rcases this with rfl | rfl <;> simp <;> omega

theorem log2_mul_pow {M : Nat} (hM : M ≠ 0) (k : Nat) :
    Nat.log2 (M * 2 ^ k) = Nat.log2 M + k := by
  have hMk : M * 2 ^ k ≠ 0 := Nat.mul_ne_zero hM (by simp)
  apply Nat.le_antisymm
  · have : Nat.log2 (M * 2 ^ k) < Nat.log2 M + k + 1 := by
      rw [Nat.log2_lt hMk, Nat.pow_succ, Nat.pow_add]
      have := @Nat.lt_log2_self M
      rw [Nat.pow_succ] at this
      have h2 := Nat.mul_lt_mul_of_pos_right this (two_pow_pos' k)
      calc M * 2 ^ k < 2 ^ Nat.log2 M * 2 * 2 ^ k := h2
        _ = 2 ^ Nat.log2 M * 2 ^ k * 2 := by rw [Nat.mul_right_comm]
    omega
  · rw [Nat.le_log2 hMk, Nat.pow_add]
    exact Nat.mul_le_mul_right _ (Nat.log2_self_le hM)

theorem bexp_lt (x : Nat) : bexp f x < 2 ^ f.e := Nat.mod_lt _ (two_pow_pos' _)
theorem frac_lt (x : Nat) : frac f x < 2 ^ f.m := Nat.mod_lt _ (two_pow_pos' _)

theorem bias_lt_maxE (hf : f.WF) : f.bias < f.maxE := by
  unfold Fmt.bias Fmt.maxE
  have : 2 ^ (f.e - 1) < 2 ^ f.e := Nat.pow_lt_pow_right (by decide) (by have := hf.1; omega)
  have : 1 ≤ 2 ^ (f.e - 1) := two_pow_pos' _
  omega

theorem one_le_bias (hf : f.WF) : 1 ≤ f.bias := by
  unfold Fmt.bias
  have : 2 ≤ 2 ^ (f.e - 1) := by
    have := Nat.pow_le_pow_right (n := 2) (by decide) (show 1 ≤ f.e - 1 by have := hf.1; omega)
    simpa using this
  omega

/-- The significand of a finite value is below `2^(m+1)`. -/
theorem mant_lt (x : Nat) : mant f x < 2 ^ (f.m + 1) := by
  unfold mant
  have := frac_lt (f := f) x
  rw [Nat.pow_succ]
  split <;> omega

/-- Rounding is exact on a value of the form `mant x * 2^k * 2^(expo x - k)`: it returns `x`.
This one lemma carries every identity rewrite: `x * 1`, `x / 1`, `x + (-0)`. -/
theorem round_scaled (hf : f.WF) {x : Nat} (hx : x < 2 ^ f.width) (hfin : isFinite f x = true)
    (hnz : mant f x ≠ 0) (k : Nat) :
    round f (sgn f x) (mant f x * 2 ^ k) (expo f x - k) = x := by
  have hMlt := mant_lt (f := f) x
  have hbl := bexp_lt (f := f) x
  have hfl := frac_lt (f := f) x
  have hfin' : bexp f x ≠ f.maxE := by simpa [isFinite] using hfin
  have hmaxE : f.maxE = 2 ^ f.e - 1 := rfl
  have hbias := one_le_bias hf
  have hbm := bias_lt_maxE hf
  -- The rounding exponent `q` equals `expo x`.
  have hq : max ((Nat.log2 (mant f x * 2 ^ k) : Int) + (expo f x - k) - f.m) f.qmin = expo f x := by
    rw [log2_mul_pow hnz]
    unfold expo Fmt.qmin
    by_cases hb : bexp f x = 0
    · -- subnormal: `log2 M < m`
      have hM : mant f x = frac f x := by simp [mant, hb]
      have : Nat.log2 (mant f x) < f.m := by
        rw [Nat.log2_lt hnz]; rw [hM]; exact hfl
      simp only [hb, ite_true]
      omega
    · have hM : mant f x = frac f x + 2 ^ f.m := by simp [mant, hb]
      have hlog : Nat.log2 (mant f x) = f.m := by
        apply Nat.le_antisymm
        · have : Nat.log2 (mant f x) < f.m + 1 := by
            rw [Nat.log2_lt hnz]; exact hMlt
          omega
        · rw [Nat.le_log2 hnz, hM]; omega
      simp only [hb, ite_false]
      omega
  -- Both branches of `round` produce the significand `mant x` at exponent `expo x`.
  have hround : round f (sgn f x) (mant f x * 2 ^ k) (expo f x - k) =
      finish f (sgn f x) (mant f x) (expo f x) := by
    unfold round
    have hne : mant f x * 2 ^ k ≠ 0 := Nat.mul_ne_zero hnz (by simp)
    simp only [hne, ite_false, hq]
    split
    · rename_i hle
      have hk : k = 0 := by omega
      subst hk
      simp
    · rename_i hgt
      have hk : (expo f x - (expo f x - ↑k)).toNat = k := by omega
      simp only [hk]
      have hk1 : 1 ≤ k := by omega
      have hdiv : mant f x * 2 ^ k / 2 ^ k = mant f x := Nat.mul_div_cancel _ (two_pow_pos' k)
      have hmod : mant f x * 2 ^ k % 2 ^ k = 0 := Nat.mul_mod_left _ _
      have hh : 1 ≤ 2 ^ k / 2 := by
        have : 2 ≤ 2 ^ k := by
          have := Nat.pow_le_pow_right (n := 2) (by decide) hk1
          simpa using this
        omega
      simp only [hdiv, hmod]
      have : ¬ (2 ^ k / 2 < 0 ∨ (0 = 2 ^ k / 2 ∧ mant f x % 2 = 1)) := by omega
      simp only [this, ite_false]
  rw [hround]
  unfold finish
  have hneq : mant f x ≠ 2 ^ (f.m + 1) := by omega
  simp only [hneq, ite_false]
  by_cases hb : bexp f x = 0
  · have hM : mant f x = frac f x := by simp [mant, hb]
    have : mant f x < 2 ^ f.m := by omega
    simp only [this, ite_true]
    rw [hM, ← hb]
    exact pack_fields hx
  · have hM : mant f x = frac f x + 2 ^ f.m := by simp [mant, hb]
    have : ¬ mant f x < 2 ^ f.m := by omega
    simp only [this, ite_false]
    have hE : expo f x = (bexp f x : Int) - f.bias - f.m := by simp [expo, hb]
    have hbe : expo f x + ↑f.m + ↑f.bias = (bexp f x : Int) := by omega
    rw [hbe]
    have : ¬ ((f.maxE : Int) ≤ (bexp f x : Int)) := by omega
    simp only [this, ite_false, Int.toNat_natCast]
    rw [show mant f x - 2 ^ f.m = frac f x by omega]
    exact pack_fields hx

/-! ## Fields of constructed values -/

theorem fields_pack {s : Bool} {be fr : Nat} (hbe : be < 2 ^ f.e) (hfr : fr < 2 ^ f.m) :
    sgn f (pack f s be fr) = s ∧ bexp f (pack f s be fr) = be ∧ frac f (pack f s be fr) = fr := by
  have hp : pack f s be fr = ((if s then 1 else 0) * 2 ^ f.e + be) * 2 ^ f.m + fr := by
    unfold pack
    rw [Nat.pow_add]
    cases s <;> simp [Nat.add_mul]
  have hdiv : pack f s be fr / 2 ^ f.m = (if s then 1 else 0) * 2 ^ f.e + be := by
    rw [hp, Nat.add_comm _ fr, Nat.add_mul_div_right _ _ (two_pow_pos' _), Nat.div_eq_of_lt hfr]
    simp
  refine ⟨?_, ?_, ?_⟩
  · unfold sgn
    rw [Nat.pow_add, Nat.mul_comm, ← Nat.div_div_eq_div_mul, hdiv,
      Nat.add_comm _ be, Nat.add_mul_div_right _ _ (two_pow_pos' _), Nat.div_eq_of_lt hbe]
    cases s <;> simp
  · unfold bexp
    rw [hdiv, Nat.add_comm _ be, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hbe]
  · unfold frac
    rw [hp, Nat.add_comm _ fr, Nat.add_mul_mod_self_right, Nat.mod_eq_of_lt hfr]

theorem maxE_lt (f : Fmt) : f.maxE < 2 ^ f.e := by
  unfold Fmt.maxE; have := two_pow_pos' f.e; omega

theorem maxE_ne_zero (hf : f.WF) : f.maxE ≠ 0 := by
  have := bias_lt_maxE hf; omega

theorem zero_fields (hf : f.WF) (s : Bool) :
    sgn f (zero f s) = s ∧ bexp f (zero f s) = 0 ∧ frac f (zero f s) = 0 :=
  fields_pack (two_pow_pos' _) (two_pow_pos' _)

theorem one_fields (hf : f.WF) :
    sgn f (one f) = false ∧ bexp f (one f) = f.bias ∧ frac f (one f) = 0 :=
  fields_pack (Nat.lt_trans (bias_lt_maxE hf) (maxE_lt f)) (two_pow_pos' _)

theorem qNaN_isNaN (hf : f.WF) : isNaN f (qNaN f) = true := by
  have hm : 2 ^ (f.m - 1) < 2 ^ f.m := Nat.pow_lt_pow_right (by decide) (by have := hf.2; omega)
  have ⟨_, hb, hfr⟩ := fields_pack (f := f) (s := false) (maxE_lt f) hm
  unfold isNaN; unfold qNaN; rw [hb, hfr]
  have : 2 ^ (f.m - 1) ≠ 0 := by simp
  simp [this]

theorem eqv_refl (x : Nat) : eqv f x x = true := by simp [eqv]

theorem eqv_of_isNaN (hf : f.WF) {x : Nat} (hx : isNaN f x = true) : eqv f (qNaN f) x = true := by
  simp [eqv, qNaN_isNaN hf, hx]

/-- An infinity is the packing of its sign. -/
theorem inf_of_isInf {x : Nat} (hx : x < 2 ^ f.width) (hi : isInf f x = true) :
    inf f (sgn f x) = x := by
  simp only [isInf, Bool.and_eq_true, beq_iff_eq] at hi
  have := pack_fields hx; rw [hi.1, hi.2] at this; exact this

/-- A finite value with significand 0 is the signed zero of its sign. -/
theorem zero_of_mant {x : Nat} (hx : x < 2 ^ f.width) (hm : mant f x = 0) :
    zero f (sgn f x) = x := by
  have hb : bexp f x = 0 := by
    unfold mant at hm; split at hm
    · assumption
    · have := two_pow_pos' f.m; omega
  have hfr : frac f x = 0 := by simpa [mant, hb] using hm
  have := pack_fields hx; rw [hb, hfr] at this; exact this

theorem expo_ge_qmin {x : Nat} : f.qmin ≤ expo f x := by
  unfold expo Fmt.qmin
  split
  · omega
  · omega

/-- `round_scaled` extended to zeros. -/
theorem round_scaled' (hf : f.WF) {x : Nat} (hx : x < 2 ^ f.width) (hfin : isFinite f x = true)
    (k : Nat) : round f (sgn f x) (mant f x * 2 ^ k) (expo f x - k) = x := by
  by_cases hm : mant f x = 0
  · simp only [round, hm, Nat.zero_mul, ite_true]; exact zero_of_mant hx hm
  · exact round_scaled hf hx hfin hm k

theorem finite_of {x : Nat} (hn : isNaN f x = false) (hi : isInf f x = false) :
    isFinite f x = true := by
  simp only [isNaN, isInf, Bool.and_eq_false_iff, bne_iff_ne, ne_eq, beq_iff_eq] at hn hi
  simp only [isFinite, bne_iff_ne, ne_eq]
  intro h; rcases hn with hn | hn <;> rcases hi with hi | hi <;> simp_all

/-! ## The sound rewrites of `tryOptimizeArithmeticInst` -/

/-- `x * 1 → x` (slang-ir-peephole.cpp:301-304) preserves the result for every `x`. -/
theorem mul_one_right (hf : f.WF) {x : Nat} (hx : x < 2 ^ f.width) :
    eqv f (mul f x (one f)) x = true := by
  have ⟨hs1, hb1, hf1⟩ := one_fields hf
  have hb0 : f.bias ≠ 0 := by have := one_le_bias hf; omega
  have hnN : isNaN f (one f) = false := by
    simp [isNaN, hb1, hf1]
  have hnI : isInf f (one f) = false := by
    simp [isInf, hb1]; have := bias_lt_maxE hf; omega
  have hnZ : isZero f (one f) = false := by simp [isZero, hb1, hb0]
  have hm1 : mant f (one f) = 2 ^ f.m := by simp [mant, hb1, hf1, hb0]
  have he1 : expo f (one f) = -(f.m : Int) := by simp [expo, hb1, hb0]
  unfold mul
  cases hN : isNaN f x
  · cases hI : isInf f x
    · simp only [hN, hnN, hI, hnI, hs1, Bool.or_false, Bool.false_eq_true, ite_false,
        Bool.bne_false]
      rw [hm1, he1, show expo f x + -(f.m : Int) = expo f x - (f.m : Nat) by omega]
      rw [round_scaled' hf hx (finite_of hN hI)]
      exact eqv_refl x
    · have hZ : isZero f x = false := by
        simp only [isInf, Bool.and_eq_true, beq_iff_eq] at hI
        simp [isZero, hI.1, maxE_ne_zero hf]
      simp only [hN, hnN, hI, hZ, hnZ, hs1, Bool.or_false, Bool.true_or, ite_true,
        Bool.false_eq_true, ite_false, Bool.bne_false]
      rw [inf_of_isInf hx hI]; exact eqv_refl x
  · simp only [hN, Bool.true_or, ite_true]; exact eqv_of_isNaN hf hN

/-- `1 * x → x` (slang-ir-peephole.cpp:297-300) preserves the result for every `x`. -/
theorem mul_one_left (hf : f.WF) {x : Nat} (hx : x < 2 ^ f.width) :
    eqv f (mul f (one f) x) x = true := by
  have h : mul f (one f) x = mul f x (one f) := by
    unfold mul
    rw [Nat.mul_comm (mant f (one f)), Int.add_comm (expo f (one f))]
    cases sgn f x <;> cases sgn f (one f) <;>
      cases isNaN f x <;> cases isNaN f (one f) <;> cases isInf f x <;> cases isInf f (one f) <;>
      cases isZero f x <;> cases isZero f (one f) <;> rfl
  rw [h]; exact mul_one_right hf hx

/-- `x / 1 → x` (slang-ir-peephole.cpp:320-323) preserves the result for every `x`. -/
theorem div_one (hf : f.WF) {x : Nat} (hx : x < 2 ^ f.width) :
    eqv f (div f x (one f)) x = true := by
  have ⟨hs1, hb1, hf1⟩ := one_fields hf
  have hb0 : f.bias ≠ 0 := by have := one_le_bias hf; omega
  have hnN : isNaN f (one f) = false := by simp [isNaN, hb1, hf1]
  have hnI : isInf f (one f) = false := by
    simp [isInf, hb1]; have := bias_lt_maxE hf; omega
  have hnZ : isZero f (one f) = false := by simp [isZero, hb1, hb0]
  have hm1 : mant f (one f) = 2 ^ f.m := by simp [mant, hb1, hf1, hb0]
  have he1 : expo f (one f) = -(f.m : Int) := by simp [expo, hb1, hb0]
  unfold div
  cases hN : isNaN f x
  · cases hI : isInf f x
    · simp only [hN, hnN, hI, hnI, hnZ, hs1, Bool.or_false, Bool.false_eq_true, ite_false,
        Bool.bne_false]
      rw [hm1, he1]
      have hK : f.m ≤ divExtra f := by unfold divExtra; omega
      have hq : mant f x * 2 ^ divExtra f / 2 ^ f.m = mant f x * 2 ^ (divExtra f - f.m) := by
        rw [show divExtra f = (divExtra f - f.m) + f.m by omega, Nat.pow_add, ← Nat.mul_assoc,
          Nat.mul_div_cancel _ (two_pow_pos' _)]
        simp
      have hr : mant f x * 2 ^ divExtra f % 2 ^ f.m = 0 := by
        rw [show divExtra f = (divExtra f - f.m) + f.m by omega, Nat.pow_add, ← Nat.mul_assoc]
        exact Nat.mul_mod_left _ _
      rw [hq, hr]
      simp only [ite_true, Nat.add_zero]
      rw [show 2 * (mant f x * 2 ^ (divExtra f - f.m)) = mant f x * 2 ^ (divExtra f - f.m + 1) by
            rw [Nat.pow_succ]; rw [Nat.mul_comm 2, Nat.mul_assoc]]
      rw [show expo f x - -(f.m : Int) - (divExtra f : Int) - 1
            = expo f x - ((divExtra f - f.m + 1 : Nat) : Int) by omega]
      rw [round_scaled' hf hx (finite_of hN hI)]
      exact eqv_refl x
    · simp only [hN, hnN, hI, hnI, hs1, Bool.or_false, Bool.false_eq_true, ite_true, ite_false,
        Bool.bne_false]
      rw [inf_of_isInf hx hI]; exact eqv_refl x
  · simp only [hN, Bool.true_or, ite_true]; exact eqv_of_isNaN hf hN

theorem aligned_of_mant_zero {x : Nat} (hm : mant f x = 0) (E : Int) : aligned f x E = 0 := by
  simp [aligned, hm]

/-- `x + (-0.0) → x` preserves the result for every `x`. The peephole pass applies it under
`isZero`, which also matches `+0.0`, where it is unsound (see `Counter.add_posZero`). -/
theorem add_negZero_right (hf : f.WF) {x : Nat} (hx : x < 2 ^ f.width) :
    eqv f (add f x (zero f true)) x = true := by
  have ⟨hs0, hb0, hf0⟩ := zero_fields hf true
  have hnN : isNaN f (zero f true) = false := by simp [isNaN, hb0, hf0]
  have hnI : isInf f (zero f true) = false := by simp [isInf, hb0, maxE_ne_zero hf, Ne.symm]
  have hm0 : mant f (zero f true) = 0 := by simp [mant, hb0, hf0]
  have he0 : expo f (zero f true) = f.qmin := by simp [expo, hb0]
  unfold add
  cases hN : isNaN f x
  · cases hI : isInf f x
    · simp only [hN, hnN, hI, hnI, Bool.or_false, Bool.false_eq_true, ite_false]
      rw [he0, aligned_of_mant_zero hm0, Int.add_zero,
        show min (expo f x) f.qmin = f.qmin by have := expo_ge_qmin (f := f) (x := x); omega]
      have hfin := finite_of hN hI
      by_cases hm : mant f x = 0
      · rw [aligned_of_mant_zero hm]; simp only [ite_true, hs0, Bool.and_true]
        rw [zero_of_mant hx hm]; exact eqv_refl x
      · have hpos : 0 < mant f x * 2 ^ (expo f x - f.qmin).toNat :=
          Nat.mul_pos (Nat.pos_of_ne_zero hm) (two_pow_pos' _)
        have hk : f.qmin = expo f x - ((expo f x - f.qmin).toNat : Nat) := by
          have := expo_ge_qmin (f := f) (x := x); omega
        unfold aligned
        cases hsx : sgn f x
        · simp only [Bool.false_eq_true, ite_false, Int.one_mul]
          have hne : ((mant f x * 2 ^ (expo f x - f.qmin).toNat : Nat) : Int) ≠ 0 := by omega
          simp only [hne, ite_false]
          have hlt : ¬ (((mant f x * 2 ^ (expo f x - f.qmin).toNat : Nat) : Int) < 0) := by omega
          simp only [hlt, decide_false, Int.natAbs_natCast]
          conv => lhs; arg 2; rw [← hsx]
          rw [show round f (sgn f x) (mant f x * 2 ^ (expo f x - f.qmin).toNat) f.qmin
              = round f (sgn f x) (mant f x * 2 ^ (expo f x - f.qmin).toNat)
                  (expo f x - ((expo f x - f.qmin).toNat : Nat)) by rw [← hk]]
          rw [round_scaled' hf hx hfin]; exact eqv_refl x
        · simp only [ite_true]
          have hne : -1 * ((mant f x * 2 ^ (expo f x - f.qmin).toNat : Nat) : Int) ≠ 0 := by omega
          simp only [hne, ite_false]
          have hlt : -1 * ((mant f x * 2 ^ (expo f x - f.qmin).toNat : Nat) : Int) < 0 := by omega
          simp only [hlt, decide_true]
          rw [show (-1 * ((mant f x * 2 ^ (expo f x - f.qmin).toNat : Nat) : Int)).natAbs
              = mant f x * 2 ^ (expo f x - f.qmin).toNat by omega]
          conv => lhs; arg 2; rw [← hsx]
          rw [show round f (sgn f x) (mant f x * 2 ^ (expo f x - f.qmin).toNat) f.qmin
              = round f (sgn f x) (mant f x * 2 ^ (expo f x - f.qmin).toNat)
                  (expo f x - ((expo f x - f.qmin).toNat : Nat)) by rw [← hk]]
          rw [round_scaled' hf hx hfin]; exact eqv_refl x
    · simp only [hN, hnN, hI, hnI, Bool.or_false, Bool.false_eq_true, Bool.false_and, ite_true,
        ite_false]
      exact eqv_refl x
  · simp only [hN, Bool.true_or, ite_true]; exact eqv_of_isNaN hf hN

/-- `(-0.0) + x → x` preserves the result for every `x`. -/
theorem add_negZero_left (hf : f.WF) {x : Nat} (hx : x < 2 ^ f.width) :
    eqv f (add f (zero f true) x) x = true := by
  have ⟨hs0, hb0, hf0⟩ := zero_fields hf true
  have hnN : isNaN f (zero f true) = false := by simp [isNaN, hb0, hf0]
  have hnI : isInf f (zero f true) = false := by simp [isInf, hb0, maxE_ne_zero hf, Ne.symm]
  have h : add f (zero f true) x = add f x (zero f true) := by
    unfold add
    rw [hnN, hnI, hs0, Int.min_comm (expo f (zero f true)), Bool.and_comm]
    cases isNaN f x <;> cases isInf f x <;> simp [Int.add_comm]
  rw [h]; exact add_negZero_right hf hx

theorem neg_posZero (hf : f.WF) : neg f (zero f false) = zero f true := by
  have ⟨hs, _, _⟩ := zero_fields hf false
  unfold neg; rw [hs]; simp [zero, pack]

/-- `x - 0.0 → x` (slang-ir-peephole.cpp:283-286 with a `+0.0` operand) preserves the result for
every `x`. -/
theorem sub_posZero (hf : f.WF) {x : Nat} (hx : x < 2 ^ f.width) :
    eqv f (sub f x (zero f false)) x = true := by
  unfold sub; rw [neg_posZero hf]; exact add_negZero_right hf hx

/-! ## Instances for the three formats -/

theorem half_WF : half.WF := ⟨by decide, by decide⟩
theorem single_WF : single.WF := ⟨by decide, by decide⟩
theorem double_WF : double.WF := ⟨by decide, by decide⟩

/-- The sound peephole rewrites, for every binary32 bit pattern. -/
theorem sound_rewrites_single (x : Nat) (hx : x < 2 ^ 32) :
    eqv single (mul single x (one single)) x ∧ eqv single (mul single (one single) x) x ∧
    eqv single (div single x (one single)) x ∧ eqv single (add single x (zero single true)) x ∧
    eqv single (add single (zero single true) x) x ∧ eqv single (sub single x (zero single false)) x :=
  ⟨mul_one_right single_WF hx, mul_one_left single_WF hx, div_one single_WF hx,
   add_negZero_right single_WF hx, add_negZero_left single_WF hx, sub_posZero single_WF hx⟩

end Slang.Float

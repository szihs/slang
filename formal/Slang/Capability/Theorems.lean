/-
Facts about the run-time capability set, proved for every universe of targets,
stages and atoms.

1. How the run-time set built from a list of alternatives
   (`CapabilitySet(name)`, `addConjunction`) is satisfied: a target meets it
   when, at the target's own (target, stage), it contains EVERY alternative
   that landed there. The documents ask for SOME alternative. The two agree
   when at most one alternative lands there.
2. Algebra of `join`, `implies`.
-/
import Slang.Capability.Mask
import Slang.Capability.Intended
import Slang.Capability.Runtime

namespace Slang.Capability.Runtime

open Mask

variable {T S : Nat}

theorem or_sub_iff {a b c : Mask} : sub (a ||| b) c ↔ sub a c ∧ sub b c :=
  ⟨fun h => ⟨sub_of_or_sub_left h, sub_of_or_sub_right h⟩, fun ⟨h1, h2⟩ => or_sub h1 h2⟩

/-! ## 1. Building from alternatives -/

/-- One step of `addConj` at a fixed (t, s). -/
def step (K : Keys T S) (t : Fin T) (s : Fin S) (acc : Option Mask) (a : Mask) : Option Mask :=
  if RSet.lands K a t s then
    some (match acc with
      | none => RSet.expand K a t s
      | some o => o ||| RSet.expand K a t s)
  else acc

theorem foldl_addConj (K : Keys T S) (R : List Mask) (f : Fin T → Fin S → Option Mask) :
    R.foldl (RSet.addConj K) (RSet.sets f) =
      RSet.sets (fun t s => R.foldl (step K t s) (f t s)) := by
  induction R generalizing f with
  | nil => rfl
  | cons a R ih =>
    simp only [List.foldl_cons]
    rw [show RSet.addConj K (RSet.sets f) a =
          RSet.sets (fun t s => step K t s (f t s) a) from rfl, ih]

theorem get_ofAlts (K : Keys T S) (R : List Mask) (t : Fin T) (s : Fin S) :
    (RSet.ofAlts K R).get t s = R.foldl (step K t s) none := by
  unfold RSet.ofAlts RSet.empty
  rw [foldl_addConj]; rfl

theorem step_ok (K : Keys T S) (t : Fin T) (s : Fin S) (P : Mask) (acc : Option Mask)
    (a : Mask) :
    (∀ o, step K t s acc a = some o → sub o P) ↔
      (∀ o, acc = some o → sub o P) ∧
        (RSet.lands K a t s = true → sub (RSet.expand K a t s) P) := by
  unfold step
  by_cases hl : RSet.lands K a t s = true
  · rw [if_pos hl]
    cases acc with
    | none =>
      simp only [Option.some.injEq, forall_eq', reduceCtorEq, false_implies, implies_true,
        true_and, hl, true_implies]
    | some o =>
      simp only [Option.some.injEq, forall_eq', hl, true_implies, or_sub_iff]
  · rw [if_neg hl]
    simp [hl]

/-- The stored set at (t, s) is contained in `P` exactly when every
alternative that lands there, expanded, is. -/
theorem foldl_step_sub (K : Keys T S) (t : Fin T) (s : Fin S) (P : Mask) :
    ∀ (R : List Mask) (acc : Option Mask) (m : Mask), R.foldl (step K t s) acc = some m →
      (sub m P ↔ (∀ o, acc = some o → sub o P) ∧
        ∀ a ∈ R, RSet.lands K a t s = true → sub (RSet.expand K a t s) P) := by
  intro R
  induction R with
  | nil =>
    intro acc m h
    simp only [List.foldl_nil] at h
    subst h
    simp
  | cons a R ih =>
    intro acc m h
    simp only [List.foldl_cons] at h
    rw [ih _ m h, step_ok]
    simp only [List.mem_cons, forall_eq_or_imp, and_assoc]

theorem foldl_step_none_iff (K : Keys T S) (t : Fin T) (s : Fin S) :
    ∀ (R : List Mask) (acc : Option Mask),
      R.foldl (step K t s) acc = none ↔ acc = none ∧ ∀ a ∈ R, RSet.lands K a t s = false := by
  intro R
  induction R with
  | nil => intro acc; simp
  | cons a R ih =>
    intro acc
    simp only [List.foldl_cons, ih, List.mem_cons, forall_eq_or_imp]
    unfold step
    by_cases hl : RSet.lands K a t s = true
    · simp [hl]
    · simp at hl; simp [hl]

/-- The alternatives of `R` that land on (t, s). -/
def group (K : Keys T S) (R : List Mask) (t : Fin T) (s : Fin S) : List Mask :=
  R.filter (fun a => RSet.lands K a t s)

theorem get_ofAlts_isSome_iff (K : Keys T S) (R : List Mask) (t : Fin T) (s : Fin S) :
    ((RSet.ofAlts K R).get t s).isSome ↔ group K R t s ≠ [] := by
  rw [get_ofAlts]
  constructor
  · intro h hg
    have : R.foldl (step K t s) none = none := by
      rw [foldl_step_none_iff]
      refine ⟨rfl, fun a ha => ?_⟩
      have : a ∉ group K R t s := by rw [hg]; simp
      simp [group, ha] at this; simpa using this
    rw [this] at h; simp at h
  · intro hg
    cases h : R.foldl (step K t s) none with
    | some _ => rfl
    | none =>
      rw [foldl_step_none_iff] at h
      exfalso; apply hg
      apply List.filter_eq_nil_iff.mpr
      intro a ha; simp [h.2 a ha]

/-- Satisfaction of one stored entry, in terms of the alternatives. -/
theorem entry_sub_iff (K : Keys T S) (R : List Mask) (t : Fin T) (s : Fin S) (P m : Mask)
    (h : (RSet.ofAlts K R).get t s = some m) :
    sub m P ↔ ∀ a ∈ group K R t s, sub (RSet.expand K a t s) P := by
  rw [get_ofAlts] at h
  rw [foldl_step_sub K t s P R none m h]
  simp [group]

theorem mem_decode_sets (f : Fin T → Fin S → Option Mask) (m : Mask)
    (hne : RSet.allNone f = false) :
    m ∈ RSet.decode (RSet.sets f) ↔ ∃ t s, f t s = some m := by
  simp [RSet.decode, hne, List.mem_flatMap, List.mem_filterMap, List.mem_finRange]

theorem allNone_false_iff (f : Fin T → Fin S → Option Mask) :
    RSet.allNone f = false ↔ ∃ t s, (f t s).isSome := by
  simp [RSet.allNone, List.all_eq_false, List.mem_finRange, Option.isNone_iff_eq_none,
    Option.isSome_iff_ne_none]

/-- Run-time satisfaction of a set built from alternatives (non-degenerate
case: something landed). A target `P` satisfies it when at SOME (t, s) where
alternatives landed, it contains ALL of them. -/
theorem sat_decode_ofAlts_iff (K : Keys T S) (R : List Mask) (P : Mask)
    (hR : ∃ t s, group K R t s ≠ []) :
    Intended.sat P (RSet.decode (RSet.ofAlts K R)) ↔
      ∃ t s, group K R t s ≠ [] ∧ ∀ a ∈ group K R t s, sub (RSet.expand K a t s) P := by
  have hsets : RSet.ofAlts K R = RSet.sets (fun t s => (RSet.ofAlts K R).get t s) := by
    unfold RSet.ofAlts RSet.empty; rw [foldl_addConj]; rfl
  have hne : RSet.allNone (fun t s => (RSet.ofAlts K R).get t s) = false := by
    rw [allNone_false_iff]
    obtain ⟨t, s, h⟩ := hR
    exact ⟨t, s, (get_ofAlts_isSome_iff K R t s).2 h⟩
  rw [hsets]
  unfold Intended.sat
  simp only [mem_decode_sets _ _ hne]
  constructor
  · rintro ⟨m, ⟨t, s, hm⟩, hmP⟩
    refine ⟨t, s, ?_, (entry_sub_iff K R t s P m hm).1 hmP⟩
    rw [← get_ofAlts_isSome_iff]; simp [hm]
  · rintro ⟨t, s, hg, hall⟩
    have hs := (get_ofAlts_isSome_iff K R t s).2 hg
    obtain ⟨m, hm⟩ := Option.isSome_iff_exists.1 hs
    exact ⟨m, ⟨t, s, hm⟩, (entry_sub_iff K R t s P m hm).2 hall⟩

theorem sub_expand (K : Keys T S) (a : Mask) (t : Fin T) (s : Fin S) :
    sub a (RSet.expand K a t s) := by
  unfold RSet.expand
  exact sub_trans (sub_or_left a _) (sub_or_left _ _)

theorem mem_group {K : Keys T S} {R : List Mask} {t : Fin T} {s : Fin S} {a : Mask} :
    a ∈ group K R t s ↔ a ∈ R ∧ RSet.lands K a t s = true := by
  simp [group]

/-- Soundness direction: whatever the run-time set accepts, the documented
meaning accepts too. (The merge only ever makes requirements stronger.) -/
theorem runtime_sat_imp_intended (K : Keys T S) (R : List Mask) (P : Mask)
    (hR : ∃ t s, group K R t s ≠ [])
    (h : Intended.sat P (RSet.decode (RSet.ofAlts K R))) : Intended.sat P R := by
  obtain ⟨t, s, hg, hall⟩ := (sat_decode_ofAlts_iff K R P hR).1 h
  obtain ⟨a, ha⟩ := List.exists_mem_of_ne_nil _ hg
  exact ⟨a, (mem_group.1 ha).1, sub_trans (sub_expand K a t s) (hall a ha)⟩

/-- A well-formed target: one target `tP` and one stage `sP`, with their
closures, and no other target or stage atom. -/
structure WellFormed (K : Keys T S) (P : Mask) (tP : Fin T) (sP : Fin S) : Prop where
  onlyT : ∀ t, P.testBit (K.tAtom t) = true → t = tP
  onlyS : ∀ s, P.testBit (K.sAtom s) = true → s = sP
  tClos : sub (K.tClos tP) P
  sClos : sub (K.sClos sP) P

/-- A target atom's closure contains the atom (true for every target and stage
in the generated tables: `canonicalRepresentation[0]` of a `def` contains the
atom itself, generator :924-929). -/
structure ClosuresHaveKey (K : Keys T S) : Prop where
  t : ∀ t, (K.tClos t).testBit (K.tAtom t) = true
  s : ∀ s, (K.sClos s).testBit (K.sAtom s) = true

theorem targetOf_some {K : Keys T S} {m : Mask} {t : Fin T} (h : targetOf K m = some t) :
    m.testBit (K.tAtom t) = true := by
  unfold targetOf at h
  have := List.find?_some h
  simpa using this

theorem stageOf_some {K : Keys T S} {m : Mask} {s : Fin S} (h : stageOf K m = some s) :
    m.testBit (K.sAtom s) = true := by
  unfold stageOf at h
  have := List.find?_some h
  simpa using this

/-- The expanded alternative carries its (t, s) atoms. -/
theorem expand_has_t (K : Keys T S) (hK : ClosuresHaveKey K) (a : Mask) (t : Fin T) (s : Fin S)
    (hl : RSet.lands K a t s = true) : (RSet.expand K a t s).testBit (K.tAtom t) = true := by
  unfold RSet.lands at hl
  unfold RSet.expand
  simp only [Nat.testBit_or]
  cases ht : targetOf K a with
  | none => simp [hK.t t]
  | some t' =>
    rw [ht] at hl
    simp only [Bool.and_eq_true, beq_iff_eq] at hl
    rw [← hl.1, targetOf_some ht]; simp

theorem expand_has_s (K : Keys T S) (hK : ClosuresHaveKey K) (a : Mask) (t : Fin T) (s : Fin S)
    (hl : RSet.lands K a t s = true) : (RSet.expand K a t s).testBit (K.sAtom s) = true := by
  unfold RSet.lands at hl
  unfold RSet.expand
  simp only [Nat.testBit_or]
  cases hs : stageOf K a with
  | none => simp [hK.s s]
  | some s' =>
    rw [hs] at hl
    simp only [Bool.and_eq_true, beq_iff_eq] at hl
    rw [← hl.2, stageOf_some hs]; simp

/-- The documented meaning, on a well-formed target: some alternative that
lands on the target's own (target, stage) is contained in it. -/
theorem intended_sat_iff (K : Keys T S) (R : List Mask) (P : Mask) (tP : Fin T) (sP : Fin S)
    (hP : WellFormed K P tP sP) :
    Intended.sat P R ↔ ∃ a ∈ group K R tP sP, sub (RSet.expand K a tP sP) P := by
  constructor
  · rintro ⟨a, ha, haP⟩
    have hl : RSet.lands K a tP sP = true := by
      unfold RSet.lands
      cases ht : targetOf K a <;> cases hs : stageOf K a <;>
        simp only [Bool.and_true, Bool.true_and, beq_iff_eq, Bool.and_eq_true] <;>
        first
        | exact hP.onlyT _ (has_of_sub haP (targetOf_some ht))
        | exact hP.onlyS _ (has_of_sub haP (stageOf_some hs))
        | exact ⟨hP.onlyT _ (has_of_sub haP (targetOf_some ht)),
                 hP.onlyS _ (has_of_sub haP (stageOf_some hs))⟩
        | trivial
    refine ⟨a, mem_group.2 ⟨ha, hl⟩, ?_⟩
    unfold RSet.expand
    refine or_sub (or_sub haP ?_) ?_
    · split
      · exact hP.tClos
      · exact zero_sub P
    · split
      · exact hP.sClos
      · exact zero_sub P
  · rintro ⟨a, ha, h⟩
    exact ⟨a, (mem_group.1 ha).1, sub_trans (sub_expand K a tP sP) h⟩

/-- The run-time meaning, on a well-formed target: EVERY alternative that lands
on the target's own (target, stage) is contained in it (and at least one
landed there). -/
theorem runtime_sat_iff (K : Keys T S) (hK : ClosuresHaveKey K) (R : List Mask) (P : Mask)
    (tP : Fin T) (sP : Fin S) (hP : WellFormed K P tP sP) (hR : ∃ t s, group K R t s ≠ []) :
    Intended.sat P (RSet.decode (RSet.ofAlts K R)) ↔
      group K R tP sP ≠ [] ∧ ∀ a ∈ group K R tP sP, sub (RSet.expand K a tP sP) P := by
  rw [sat_decode_ofAlts_iff K R P hR]
  constructor
  · rintro ⟨t, s, hg, hall⟩
    obtain ⟨a, ha⟩ := List.exists_mem_of_ne_nil _ hg
    have hl := (mem_group.1 ha).2
    have hsub := hall a ha
    have ht : t = tP := hP.onlyT t (has_of_sub hsub (expand_has_t K hK a t s hl))
    have hs : s = sP := hP.onlyS s (has_of_sub hsub (expand_has_s K hK a t s hl))
    subst ht; subst hs
    exact ⟨hg, hall⟩
  · rintro ⟨hg, hall⟩
    exact ⟨tP, sP, hg, hall⟩

/-- Where the two agree: if at most one alternative lands on the target's
(target, stage), run-time satisfaction is the documented one. -/
theorem runtime_eq_intended_of_unique (K : Keys T S) (hK : ClosuresHaveKey K) (R : List Mask)
    (P : Mask) (tP : Fin T) (sP : Fin S) (hP : WellFormed K P tP sP)
    (hR : ∃ t s, group K R t s ≠ []) (huniq : (group K R tP sP).length ≤ 1) :
    Intended.sat P (RSet.decode (RSet.ofAlts K R)) ↔ Intended.sat P R := by
  rw [runtime_sat_iff K hK R P tP sP hP hR, intended_sat_iff K R P tP sP hP]
  cases hg : group K R tP sP with
  | nil => simp
  | cons a rest =>
    cases rest with
    | nil => simp
    | cons b rest' => rw [hg] at huniq; simp at huniq

/-! ## 2. Algebra of the run-time operations -/

namespace RSet

/-- Equality test over the finite key space. -/
def beq : RSet T S → RSet T S → Bool
  | invalid, invalid => true
  | sets f, sets g => (List.finRange T).all fun t => (List.finRange S).all fun s => f t s == g t s
  | _, _ => false

theorem beq_iff (a b : RSet T S) : beq a b = true ↔ a = b := by
  cases a with
  | invalid => cases b <;> simp [beq]
  | sets f =>
    cases b with
    | invalid => simp [beq]
    | sets g =>
      simp only [beq, List.all_eq_true, List.mem_finRange, true_implies, beq_iff_eq, sets.injEq]
      constructor
      · intro h; funext t s; exact h t s
      · intro h; subst h; simp

instance : DecidableEq (RSet T S) := fun a b => decidable_of_iff _ (beq_iff a b)

theorem isEmpty_sets (f : Fin T → Fin S → Option Mask) : (sets f).isEmpty = allNone f := rfl

theorem allNone_iff (f : Fin T → Fin S → Option Mask) :
    allNone f = true ↔ ∀ t s, f t s = none := by
  simp [allNone, List.all_eq_true, List.mem_finRange, Option.isNone_iff_eq_none]

theorem sets_eq_empty_of_allNone {f : Fin T → Fin S → Option Mask} (h : allNone f = true) :
    sets f = (empty : RSet T S) := by
  rw [allNone_iff] at h
  unfold empty; congr; funext t s; exact h t s

theorem join_empty_left (a : RSet T S) : join empty a = a := by
  unfold join; simp [isEmpty, empty, allNone]

theorem empty_isEmpty : (empty : RSet T S).isEmpty = true := by
  simp [isEmpty, empty, allNone]

theorem join_empty_right (a : RSet T S) : join a empty = a := by
  cases a with
  | invalid => rfl
  | sets f =>
    by_cases h : allNone f = true
    · rw [sets_eq_empty_of_allNone h, join_empty_left]
    · unfold join
      rw [if_neg (by simp [isEmpty, isInvalid, empty, h]),
        if_neg (by simp [isInvalid]), if_pos empty_isEmpty]

theorem join_invalid_left (a : RSet T S) : join invalid a = invalid := by
  unfold join
  cases a <;> simp [isEmpty, isInvalid]

theorem join_invalid_right (a : RSet T S) : join a invalid = invalid := by
  unfold join; simp [isInvalid]

/-- The pointwise part of `join`. -/
def meet (f g : Fin T → Fin S → Option Mask) : Fin T → Fin S → Option Mask := fun t s =>
  match f t s, g t s with
  | some x, some y => some (x ||| y)
  | _, _ => none

theorem join_sets_sets (f g : Fin T → Fin S → Option Mask) (hf : allNone f = false)
    (hg : allNone g = false) :
    join (sets f) (sets g) = if allNone (meet f g) then invalid else sets (meet f g) := by
  unfold join
  simp [isEmpty, isInvalid, hf, hg, get]
  rfl

theorem meet_comm (f g : Fin T → Fin S → Option Mask) : meet f g = meet g f := by
  funext t s; unfold meet
  cases f t s <;> cases g t s <;> simp [Nat.or_comm]

theorem meet_assoc (f g h : Fin T → Fin S → Option Mask) :
    meet (meet f g) h = meet f (meet g h) := by
  funext t s; unfold meet
  cases f t s <;> cases g t s <;> cases h t s <;> simp [Nat.or_assoc]

theorem meet_self (f : Fin T → Fin S → Option Mask) : meet f f = f := by
  funext t s; unfold meet
  cases f t s <;> simp [Nat.or_self]

theorem allNone_meet_left {f g : Fin T → Fin S → Option Mask} (h : allNone f = true) :
    allNone (meet f g) = true := by
  rw [allNone_iff] at *; intro t s; simp [meet, h t s]

theorem allNone_meet_right {f g : Fin T → Fin S → Option Mask} (h : allNone g = true) :
    allNone (meet f g) = true := by
  rw [meet_comm]; exact allNone_meet_left h

theorem join_comm (a b : RSet T S) : join a b = join b a := by
  cases a with
  | invalid => rw [join_invalid_left, join_invalid_right]
  | sets f =>
    cases b with
    | invalid => rw [join_invalid_left, join_invalid_right]
    | sets g =>
      by_cases hf : allNone f = true
      · rw [sets_eq_empty_of_allNone hf, join_empty_left, join_empty_right]
      by_cases hg : allNone g = true
      · rw [sets_eq_empty_of_allNone hg, join_empty_left, join_empty_right]
      simp only [Bool.not_eq_true] at hf hg
      rw [join_sets_sets f g hf hg, join_sets_sets g f hg hf, meet_comm]

theorem join_self (a : RSet T S) : join a a = a := by
  cases a with
  | invalid => exact join_invalid_left _
  | sets f =>
    by_cases hf : allNone f = true
    · rw [sets_eq_empty_of_allNone hf, join_empty_left]
    simp only [Bool.not_eq_true] at hf
    rw [join_sets_sets f f hf hf, meet_self]; simp [hf]

theorem join_assoc (a b c : RSet T S) : join (join a b) c = join a (join b c) := by
  cases a with
  | invalid => simp [join_invalid_left]
  | sets f =>
  by_cases hf : allNone f = true
  · rw [sets_eq_empty_of_allNone hf, join_empty_left, join_empty_left]
  simp only [Bool.not_eq_true] at hf
  cases b with
  | invalid => simp [join_invalid_left, join_invalid_right]
  | sets g =>
  by_cases hg : allNone g = true
  · rw [sets_eq_empty_of_allNone hg, join_empty_left, join_empty_right]
  simp only [Bool.not_eq_true] at hg
  cases c with
  | invalid => simp [join_invalid_right]
  | sets h =>
  by_cases hh : allNone h = true
  · rw [sets_eq_empty_of_allNone hh, join_empty_right, join_empty_right]
  simp only [Bool.not_eq_true] at hh
  rw [join_sets_sets f g hf hg, join_sets_sets g h hg hh]
  by_cases hfg : allNone (meet f g) = true
  · have : allNone (meet f (meet g h)) = true := by
      rw [← meet_assoc]; exact allNone_meet_left hfg
    simp only [hfg, ite_true, join_invalid_left]
    by_cases hgh : allNone (meet g h) = true
    · simp [hgh, join_invalid_right]
    · simp only [Bool.not_eq_true] at hgh
      simp [hgh, join_sets_sets f _ hf hgh, this]
  · simp only [Bool.not_eq_true] at hfg
    by_cases hgh : allNone (meet g h) = true
    · have : allNone (meet (meet f g) h) = true := by
        rw [meet_assoc]; exact allNone_meet_right hgh
      simp [hfg, hgh, join_invalid_right, join_sets_sets _ h hfg hh, this]
    · simp only [Bool.not_eq_true] at hgh
      simp [hfg, hgh, join_sets_sets _ h hfg hh, join_sets_sets f _ hf hgh, meet_assoc]

/-! ### `implies` -/

theorem implies_refl (a : RSet T S) : implies a a = true := by
  unfold implies
  cases a with
  | invalid => simp [isEmpty]
  | sets f =>
    by_cases hf : allNone f = true
    · simp [isEmpty, hf]
    · simp only [isEmpty, hf, Bool.false_eq_true, ite_false, List.all_eq_true]
      intro t _ s _
      cases f t s <;> simp [subb, Nat.or_self]

/-- `implies` on two non-empty valid sets, read pointwise. -/
theorem implies_sets_iff (f g : Fin T → Fin S → Option Mask) (hf : allNone f = false)
    (hg : allNone g = false) :
    implies (sets f) (sets g) = true ↔
      ∀ t s y, g t s = some y → ∃ x, f t s = some x ∧ sub y x := by
  unfold implies
  simp only [isEmpty, hf, hg, Bool.false_eq_true, ite_false, List.all_eq_true,
    List.mem_finRange, true_implies]
  constructor
  · intro h t s y hy
    have := h t s
    rw [hy] at this
    cases hx : f t s with
    | none => rw [hx] at this; simp at this
    | some x => rw [hx] at this; exact ⟨x, rfl, (subb_iff _ _).1 this⟩
  · intro h t s
    cases hy : g t s with
    | none => simp
    | some y =>
      obtain ⟨x, hx, hyx⟩ := h t s y hy
      simp [hx, (subb_iff _ _).2 hyx]

theorem implies_trans (a b c : RSet T S) (h1 : implies a b = true) (h2 : implies b c = true) :
    implies a c = true := by
  -- c empty: always implied.
  by_cases hc : c.isEmpty = true
  · unfold implies; simp [hc]
  have hb : b.isEmpty = false := by
    cases hbe : b.isEmpty
    · rfl
    · unfold implies at h2; simp [hbe] at h2; simp [hc] at h2
  have ha : a.isEmpty = false := by
    cases hae : a.isEmpty
    · rfl
    · unfold implies at h1; simp [hae, hb] at h1
  cases a with
  | invalid =>
    cases b with
    | invalid => exact h2
    | sets g => unfold implies at h1; simp [isEmpty] at h1 hb; simp [hb] at h1
  | sets f =>
    cases b with
    | invalid =>
      unfold implies at h1; simp [isEmpty] at h1 ha; simp [ha] at h1
    | sets g =>
      cases c with
      | invalid =>
        unfold implies at h2; simp [isEmpty] at h2 hb; simp [hb] at h2
      | sets k =>
        simp only [isEmpty, Bool.not_eq_true] at ha hb hc
        rw [implies_sets_iff _ _ ha hb] at h1
        rw [implies_sets_iff _ _ hb hc] at h2
        rw [implies_sets_iff _ _ ha hc]
        intro t s z hz
        obtain ⟨y, hy, hzy⟩ := h2 t s z hz
        obtain ⟨x, hx, hyx⟩ := h1 t s y hy
        exact ⟨x, hx, sub_trans hzy hyx⟩

end RSet

end Slang.Capability.Runtime

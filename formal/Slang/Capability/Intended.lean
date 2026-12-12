/-
The intended meaning of capability requirements, from the documentation.

Sources:
* docs/user-guide/05-capabilities.md:30-54. "A capability requirement can be a
  single capability atom, a conjunction of capability atoms, or a disjunction
  of conjunctions of capability atoms." Several `[require]` attributes form a
  disjunction; the requirement of `getClock` is read as "can be called from
  locations where [alternative 1] is available, or [alternative 2] ..., or
  [alternative 3]".
* docs/user-guide/05-capabilities.md:45-52. Implications are expanded, so
  each alternative is closed under atom implication.
* docs/user-guide/05-capabilities.md:56-62. Atoms of one group (targets,
  stages) are mutually exclusive; two requirements whose atoms conflict are
  incompatible.
* docs/user-guide/05-capabilities.md:281-293. `__target_switch` gives a
  disjunction: `(spirv | hlsl)` "can be called from a context where either
  `spirv` or `hlsl` capability is available".
* docs/design/capabilities.md:112-122. `|` is disjunction; the representation
  is disjunctive normal form. The design note is marked "Out of Date" in its
  title; we use it only where the user guide says the same.

What is left to the reader by the documents and fixed here:
* A target (what a compilation provides) is one set of atoms `P`, closed
  under implication.
* An alternative is satisfied by `P` when it is a subset of `P`.
-/
import Slang.Capability.Mask

namespace Slang.Capability.Intended

open Mask

/-- A requirement: a list of alternatives, each a set of atoms. -/
abbrev Req := List Mask

/-- `P` satisfies `R`: some alternative of `R` is contained in `P`.
05-capabilities.md:53-54. -/
def sat (P : Mask) (R : Req) : Prop := ∃ a ∈ R, sub a P

def satb (P : Mask) (R : Req) : Bool := R.any (fun a => subb a P)

theorem satb_iff (P : Mask) (R : Req) : satb P R = true ↔ sat P R := by
  simp [satb, sat, subb_iff]

instance (P : Mask) (R : Req) : Decidable (sat P R) :=
  decidable_of_iff _ (satb_iff P R)

/-- `R1` implies `R2`: every target that satisfies `R1` satisfies `R2`. -/
def entails (R1 R2 : Req) : Prop := ∀ P, sat P R1 → sat P R2

/-- Syntactic form: every alternative of `R1` contains an alternative of `R2`. -/
def entailsb (R1 R2 : Req) : Bool := R1.all (fun a => R2.any (fun b => subb b a))

theorem entails_iff (R1 R2 : Req) : entailsb R1 R2 = true ↔ entails R1 R2 := by
  constructor
  · intro h P ⟨a, ha, haP⟩
    simp only [entailsb, List.all_eq_true, List.any_eq_true, subb_iff] at h
    obtain ⟨b, hb, hba⟩ := h a ha
    exact ⟨b, hb, sub_trans hba haP⟩
  · intro h
    simp only [entailsb, List.all_eq_true, List.any_eq_true, subb_iff]
    intro a ha
    exact h a ⟨a, ha, sub_refl a⟩

theorem entails_refl (R : Req) : entails R R := fun _ h => h

theorem entails_trans {R1 R2 R3 : Req} (h1 : entails R1 R2) (h2 : entails R2 R3) :
    entails R1 R3 := fun P h => h2 P (h1 P h)

/-- Disjunction (`|`, several `[require]` attributes, `__target_switch` cases). -/
def or (R1 R2 : Req) : Req := R1 ++ R2

theorem sat_or (P : Mask) (R1 R2 : Req) : sat P (or R1 R2) ↔ sat P R1 ∨ sat P R2 := by
  simp [sat, or, List.mem_append]
  constructor
  · rintro ⟨a, ha | ha, h⟩
    · exact Or.inl ⟨a, ha, h⟩
    · exact Or.inr ⟨a, ha, h⟩
  · rintro (⟨a, ha, h⟩ | ⟨a, ha, h⟩)
    · exact ⟨a, Or.inl ha, h⟩
    · exact ⟨a, Or.inr ha, h⟩

/-! ## Groups of mutually exclusive atoms

05-capabilities.md:58: target atoms are mutually exclusive, and so are stage
atoms. The capdef header (slang-capabilities.capdef:23-38) says the same in
terms of "keyholes": every atom derived directly from an `abstract` atom is a
key atom, and a conjunction may hold at most one key atom per keyhole. A group
is given as the list of its atoms' indices. -/

abbrev Groups := List (List Nat)

/-- No group has two different atoms in `m`. -/
def compatible (G : Groups) (m : Mask) : Prop :=
  ∀ g ∈ G, ∀ i ∈ g, ∀ j ∈ g, m.testBit i = true → m.testBit j = true → i = j

instance (G : Groups) (m : Mask) : Decidable (compatible G m) := by
  unfold compatible; infer_instance

theorem compatible_of_sub {G : Groups} {a b : Mask} (h : sub a b) (hb : compatible G b) :
    compatible G a := fun g hg i hi j hj hia hja =>
  hb g hg i hi j hj (has_of_sub h hia) (has_of_sub h hja)

/-- Conjunction (`+`, a call inside a body, a member inside its parent):
pairwise unions, dropping the impossible ones. 05-capabilities.md:56-62. -/
def and (G : Groups) (R1 R2 : Req) : Req :=
  (R1.flatMap fun a => R2.map (a ||| ·)).filter (fun m => decide (compatible G m))

/-- On a target that is itself possible, satisfying a conjunction is
satisfying both sides. -/
theorem sat_and {G : Groups} {P : Mask} (hP : compatible G P) (R1 R2 : Req) :
    sat P (and G R1 R2) ↔ sat P R1 ∧ sat P R2 := by
  constructor
  · rintro ⟨c, hc, hcP⟩
    simp only [and, List.mem_filter, List.mem_flatMap, List.mem_map] at hc
    obtain ⟨⟨a, ha, b, hb, rfl⟩, _⟩ := hc
    exact ⟨⟨a, ha, sub_of_or_sub_left hcP⟩, ⟨b, hb, sub_of_or_sub_right hcP⟩⟩
  · rintro ⟨⟨a, ha, haP⟩, ⟨b, hb, hbP⟩⟩
    refine ⟨a ||| b, ?_, or_sub haP hbP⟩
    simp only [and, List.mem_filter, List.mem_flatMap, List.mem_map, decide_eq_true_eq]
    exact ⟨⟨a, ha, b, hb, rfl⟩, compatible_of_sub (or_sub haP hbP) hP⟩

/-- Two requirements are incompatible when their conjunction has no possible
alternative. 05-capabilities.md:61-62. -/
def incompatible (G : Groups) (R1 R2 : Req) : Prop := and G R1 R2 = []

/-- Incompatible means: no possible target satisfies both. -/
theorem incompatible_iff (G : Groups) (R1 R2 : Req) :
    incompatible G R1 R2 ↔ ¬ ∃ P, compatible G P ∧ sat P R1 ∧ sat P R2 := by
  constructor
  · rintro h ⟨P, hP, h1, h2⟩
    obtain ⟨c, hc, _⟩ := (sat_and hP R1 R2).2 ⟨h1, h2⟩
    simp [incompatible] at h; rw [h] at hc; simp at hc
  · intro h
    unfold incompatible
    cases hR : and G R1 R2 with
    | nil => rfl
    | cons c rest =>
      exfalso
      have hc : c ∈ and G R1 R2 := by rw [hR]; exact List.mem_cons_self
      have hcomp : compatible G c := by
        simp only [and, List.mem_filter, decide_eq_true_eq] at hc; exact hc.2
      exact h ⟨c, hcomp, ((sat_and hcomp R1 R2).1 ⟨c, hc, sub_refl c⟩)⟩

end Slang.Capability.Intended

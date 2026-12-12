/-
Facts about `Generator.canonical` and `Generator.canonicalize`, the functions
cap-gen prints the tables from (Slang/Capability/Gen/Emit.lean,
`Ctx.canonicals`). They hold for any capdef, so they hold for every row of the
emitted `kCapabilityNameInfos` table.
-/
import Slang.Capability.Generator

namespace Slang.Capability.Generator

open Mask

theorem foldl_inv {α β : Type} (f : β → α → β) (P : β → Prop) :
    ∀ (l : List α) (b : β), P b → (∀ b a, a ∈ l → P b → P (f b a)) → P (l.foldl f b)
  | [], _, h0, _ => h0
  | a :: l, b, h0, hs =>
    foldl_inv f P l (f b a) (hs b a (by simp) h0)
      (fun b' a' ha' hb' => hs b' a' (by simp [ha']) hb')

theorem mem_fastRemoveAt {l : List Mask} {i : Nat} {x : Mask} (h : x ∈ fastRemoveAt l i) :
    x ∈ l := by
  unfold fastRemoveAt at h
  split at h
  · exact h
  · rename_i y hy
    have hx := List.dropLast_subset _ h
    rcases List.mem_or_eq_of_mem_set hx with hx | hx
    · exact hx
    · subst hx; exact List.mem_of_getLast? hy

theorem mem_fastRemoveWhere_go {p : Mask → Bool} {x : Mask} :
    ∀ (fuel i : Nat) (l : List Mask), x ∈ fastRemoveWhere.go p fuel i l → x ∈ l
  | 0, _, _, h => h
  | fuel + 1, i, l, h => by
    unfold fastRemoveWhere.go at h
    split at h
    · split at h
      · exact mem_fastRemoveAt (mem_fastRemoveWhere_go fuel i _ h)
      · exact mem_fastRemoveWhere_go fuel (i + 1) l h
    · exact h

theorem mem_fastRemoveWhere {p : Mask → Bool} {l : List Mask} {x : Mask}
    (h : x ∈ fastRemoveWhere p l) : x ∈ l :=
  mem_fastRemoveWhere_go _ _ _ h

theorem mem_addConjunction_go {A : Atoms} {D : List Mask} {c x : Mask} :
    ∀ (rest : List Mask) (diag : Bool), x ∈ (addConjunction.go A D c rest diag).1 →
      x ∈ D ∨ x = c
  | [], _, h => by
    simp only [addConjunction.go, List.mem_append, List.mem_singleton] at h
    exact h
  | d :: rest, diag, h => by
    unfold addConjunction.go at h
    split at h
    · exact Or.inl h
    · exact mem_addConjunction_go rest _ h

/-- `addConjunction` keeps old conjunctions or adds `c`, and adds `c` only if
it is possible. -/
theorem mem_addConjunction {A : Atoms} {D : List Mask} {c x : Mask}
    (h : x ∈ (addConjunction A D c).1) : x ∈ D ∨ (x = c ∧ impossible A c = false) := by
  unfold addConjunction at h
  split at h
  · exact Or.inl h
  · rename_i hc
    have hc' : impossible A c = false := by simpa using hc
    split at h
    · simp only [List.mem_append, List.mem_singleton] at h
      rcases h with h | h
      · exact Or.inl (mem_fastRemoveWhere h)
      · exact Or.inr ⟨h, hc'⟩
    · rcases mem_addConjunction_go D false h with h | h
      · exact Or.inl h
      · exact Or.inr ⟨h, hc'⟩

theorem testBit_atom (i j : Nat) : (Mask.atom i).testBit j = decide (i = j) := by
  simp [Mask.atom, Nat.shiftLeft_eq, Nat.testBit_two_pow]

theorem impossible_atom (A : Atoms) (i : Nat) : impossible A (Mask.atom i) = false := by
  simp only [impossible, Bool.not_eq_false', decide_eq_true_eq]
  intro g _ a _ b _ ha hb
  rw [testBit_atom] at ha hb
  simp at ha hb
  omega

/-- Every conjunction in the canonical representation of a `def` contains the
atom the `def` introduces, and none is impossible (has two key atoms of one
abstract base). So every `kCapabilityNameInfos` row of a `def` lists only
conjunctions that include the atom itself. -/
theorem canonical_def (A : Atoms) (canon : Nat → List Mask) (i : Nat)
    (expr : List (List Nat)) :
    ∀ m ∈ canonical A canon (some i) expr,
      m.testBit i = true ∧ impossible A m = false := by
  intro m hm
  simp only [canonical, canonicalD, joinWithD] at hm
  split at hm
  · rename_i h; simp at h
  · split at hm
    · simp only [List.mem_singleton] at hm
      subst hm
      exact ⟨by simp [testBit_atom], impossible_atom A i⟩
    · simp only [List.foldl_cons, List.foldl_nil] at hm
      let Q : List Mask × Bool → Prop :=
        fun acc => ∀ x ∈ acc.1, x.testBit i = true ∧ impossible A x = false
      have key : Q (List.foldl (fun (acc' : List Mask × Bool) b =>
          let x := addConjunction A acc'.1 (Mask.atom i ||| b)
          (x.1, acc'.2 || x.2)) ([], false) (exprValD A canon expr).1) := by
        apply foldl_inv
        · intro x hx; simp at hx
        · intro acc b _ hacc x hx
          rcases mem_addConjunction hx with hx | ⟨hx, hposs⟩
          · exact hacc x hx
          · subst hx
            refine ⟨?_, hposs⟩
            simp [Nat.testBit_or, testBit_atom]
      exact key m hm

/-- `canonicalize` only reorders. -/
theorem canonicalize_perm (D : List Mask) : (canonicalize D).Perm D :=
  List.mergeSort_perm _ _

theorem mem_canonicalize {D : List Mask} {m : Mask} : m ∈ canonicalize D ↔ m ∈ D :=
  (canonicalize_perm D).mem_iff

end Slang.Capability.Generator

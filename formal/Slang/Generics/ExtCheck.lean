/-
Decidable check of `Slang.Generics.Ext.WF`, used by `generics-oracle` to label the programs
it evaluates.  `wfFailures` names the conditions that fail; `wfFailures_nil` shows that an
empty list means the program is well-formed.
-/
import Slang.Generics.Ext

namespace Slang.Generics.Ext
open Program

def wfFailures (P : Program) : List String :=
  (if decide ((P.mems.map (fun e => (e.1, e.2.1))).Nodup) then [] else ["coherent"]) ++
  (if decide (∀ g ∈ P.gexts, ∀ e ∈ P.mems, e.2.1 = g.2.1 → (P.reqOwner [g.1] g.2.1).isSome = true)
    then [] else ["gextFresh"]) ++
  (if decide (∀ g₁ ∈ P.gexts, ∀ g₂ ∈ P.gexts, g₁.2.1 = g₂.2.1 → g₁.1 = g₂.1) then [] else ["gextUnique"]) ++
  (if decide (∀ r₁ ∈ P.reqs, ∀ r₂ ∈ P.reqs, r₁.2 = r₂.2 → r₁.1 = r₂.1) then [] else ["reqUnique"]) ++
  (if decide (∀ a ∈ P.supers, ∀ b ∈ P.supers, a.2 = b.1 → (a.1, b.2) ∈ P.supers) then [] else ["supTrans"]) ++
  (if decide (∀ c ∈ P.confs, ∀ s ∈ P.supers, c.2 = s.1 → (c.1, s.2) ∈ P.confs) then [] else ["confSup"]) ++
  (if decide (∀ c ∈ P.confs, ∀ a ∈ P.assocs, a.1 = c.2 →
      (match P.atyFind c.1 a.2.1 with
       | some c' => P.conforms c' a.2.2
       | none => false) = true) then [] else ["assocSat"]) ++
  (if decide (∀ d ∈ P.dflts, typed P [d.1] d.2.2 = true) then [] else ["typedDflts"]) ++
  (if decide (∀ g ∈ P.gexts, typed P [g.1] g.2.2 = true) then [] else ["typedGexts"]) ++
  (if decide (∀ f ∈ P.gfuns, typed P f.1 f.2 = true) then [] else ["typedGfuns"])

theorem ite_nil {p : Prop} [Decidable p] {s : String}
    (h : (if decide p then ([] : List String) else [s]) = []) : p := by
  by_cases hp : p
  · exact hp
  · simp [hp] at h

theorem wfFailures_nil (P : Program) (h : wfFailures P = []) : WF P := by
  unfold wfFailures at h
  simp only [List.append_eq_nil_iff] at h
  obtain ⟨⟨⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩, h9⟩, h10⟩ := h
  exact ⟨ite_nil h1, ite_nil h2, ite_nil h3, ite_nil h4, ite_nil h5, ite_nil h6, ite_nil h7,
    ite_nil h8, ite_nil h9, ite_nil h10⟩

end Slang.Generics.Ext

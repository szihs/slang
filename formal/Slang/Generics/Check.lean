/-
A decision procedure for `WF`, used by the oracle to label generated programs.
-/
import Slang.Generics.Core

namespace Slang.Generics

def wfb (P : Program) : Bool :=
  decide ((P.mems.map (fun e => (e.1, e.2.1))).Nodup) &&
  decide (∀ g ∈ P.gexts, (∀ e ∈ P.mems, e.2.1 ≠ g.2.1) ∧ (∀ r ∈ P.reqs, r.2 ≠ g.2.1)) &&
  decide (∀ g₁ ∈ P.gexts, ∀ g₂ ∈ P.gexts, g₁.2.1 = g₂.2.1 → g₁.1 = g₂.1) &&
  decide (∀ r₁ ∈ P.reqs, ∀ r₂ ∈ P.reqs, r₁.2 = r₂.2 → r₁.1 = r₂.1) &&
  decide (∀ d ∈ P.dflts, typed P d.1 d.2.2 = true) &&
  decide (∀ g ∈ P.gexts, typed P g.1 g.2.2 = true) &&
  decide (∀ f ∈ P.gfuns, typed P f.1 f.2 = true)

theorem wfb_sound (P : Program) (h : wfb P = true) : WF P := by
  simp only [wfb, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩ := h
  exact ⟨h1, h2, h3, h4, h5, h6, h7⟩

/-- Which well-formedness conditions fail, by name (empty when `wfb` holds). -/
def wfFailures (P : Program) : List String :=
  (if decide ((P.mems.map (fun e => (e.1, e.2.1))).Nodup) then [] else ["coherent"]) ++
  (if decide (∀ g ∈ P.gexts, (∀ e ∈ P.mems, e.2.1 ≠ g.2.1) ∧ (∀ r ∈ P.reqs, r.2 ≠ g.2.1))
   then [] else ["gextFresh"]) ++
  (if decide (∀ g₁ ∈ P.gexts, ∀ g₂ ∈ P.gexts, g₁.2.1 = g₂.2.1 → g₁.1 = g₂.1)
   then [] else ["gextUnique"]) ++
  (if decide (∀ r₁ ∈ P.reqs, ∀ r₂ ∈ P.reqs, r₁.2 = r₂.2 → r₁.1 = r₂.1)
   then [] else ["reqUnique"]) ++
  (if decide (∀ d ∈ P.dflts, typed P d.1 d.2.2 = true) &&
      decide (∀ g ∈ P.gexts, typed P g.1 g.2.2 = true) &&
      decide (∀ f ∈ P.gfuns, typed P f.1 f.2 = true) then [] else ["typed"])

end Slang.Generics

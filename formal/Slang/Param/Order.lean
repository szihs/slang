/-
Order of evaluation of arguments and operands.

An argument or operand with side effects is modelled as a function `Store → Store × α` (new store,
value). `Frame e R W` says `e` writes only locations in `W`, and its value and the values it
writes depend only on locations in `R`.

`lr_eq_rl` (two operands) and `runL_eq_runR` (a whole argument list) say left-to-right and
right-to-left evaluation give the same store and the same values when no expression writes a
location another reads or writes. `order_counterexample` is `f(x++, x)`-shaped.
-/
import Slang.Param.Core

namespace Slang.Param.Order
open Slang.Param.Core

structure Frame {α : Type} (e : Store → Store × α) (R W : Nat → Prop) : Prop where
  out : ∀ s l, ¬ W l → (e s).1 l = s l
  dep : ∀ s s', (∀ l, R l → s l = s' l) → (e s).2 = (e s').2 ∧ ∀ l, W l → (e s).1 l = (e s').1 l

/-- Two expressions are independent when neither writes what the other reads or writes. -/
def Indep (R1 W1 R2 W2 : Nat → Prop) : Prop :=
  (∀ l, W1 l → ¬ R2 l) ∧ (∀ l, W2 l → ¬ R1 l) ∧ (∀ l, W1 l → ¬ W2 l)

/-- Evaluate `e1` then `e2`. -/
def seqLR {α β : Type} (e1 : Store → Store × α) (e2 : Store → Store × β) (s : Store) :
    Store × α × β :=
  let r1 := e1 s
  let r2 := e2 r1.1
  (r2.1, r1.2, r2.2)

/-- Evaluate `e2` then `e1`; the values are still reported in source order. -/
def seqRL {α β : Type} (e1 : Store → Store × α) (e2 : Store → Store × β) (s : Store) :
    Store × α × β :=
  let r2 := e2 s
  let r1 := e1 r2.1
  (r1.1, r1.2, r2.2)

theorem lr_eq_rl {α β : Type} (e1 : Store → Store × α) (e2 : Store → Store × β)
    (R1 W1 R2 W2 : Nat → Prop) (h1 : Frame e1 R1 W1) (h2 : Frame e2 R2 W2)
    (hi : Indep R1 W1 R2 W2) (s : Store) : seqLR e1 e2 s = seqRL e1 e2 s := by
  obtain ⟨d12, d21, dw⟩ := hi
  -- `e2` does not disturb what `e1` reads, and the other way round.
  have a1 : ∀ l, R1 l → s l = (e2 s).1 l := fun l hl => (h2.out s l (fun hw => d21 l hw hl)).symm
  have a2 : ∀ l, R2 l → (e1 s).1 l = s l := fun l hl => h1.out s l (fun hw => d12 l hw hl)
  have v1 := h1.dep s (e2 s).1 a1
  have v2 := h2.dep (e1 s).1 s a2
  simp only [seqLR, seqRL, Prod.mk.injEq]
  refine ⟨funext fun l => ?_, v1.1, v2.1⟩
  by_cases hw1 : W1 l
  · rw [h2.out _ l (fun hw2 => dw l hw1 hw2)]
    exact v1.2 l hw1
  · by_cases hw2 : W2 l
    · rw [h1.out _ l hw1]
      exact v2.2 l hw2
    · rw [h2.out _ l hw2, h1.out _ l hw1, h1.out _ l hw1, h2.out _ l hw2]

/-! ## Argument lists -/

structure Ev where
  f : Store → Store × Int
  R : Nat → Prop
  W : Nat → Prop
  ok : Frame f R W

def runL : List Ev → Store → Store × List Int
  | [], s => (s, [])
  | e :: es, s =>
    let r := e.f s
    let rs := runL es r.1
    (rs.1, r.2 :: rs.2)

def runR : List Ev → Store → Store × List Int
  | [], s => (s, [])
  | e :: es, s =>
    let rs := runR es s
    let r := e.f rs.1
    (r.1, r.2 :: rs.2)

def unionR : List Ev → Nat → Prop
  | [], _ => False
  | e :: es, l => e.R l ∨ unionR es l

def unionW : List Ev → Nat → Prop
  | [], _ => False
  | e :: es, l => e.W l ∨ unionW es l

theorem frame_runL : ∀ es : List Ev, Frame (runL es) (unionR es) (unionW es)
  | [] => ⟨fun _ _ _ => rfl, fun _ _ _ => ⟨rfl, fun _ h => absurd h id⟩⟩
  | e :: es => by
    have ih := frame_runL es
    refine ⟨fun s l hl => ?_, fun s s' hs => ?_⟩
    · simp only [runL, unionW, not_or] at hl ⊢
      rw [ih.out _ l hl.2, e.ok.out s l hl.1]
    · have d := e.ok.dep s s' (fun l h => hs l (Or.inl h))
      have agree : ∀ l, unionR es l → (e.f s).1 l = (e.f s').1 l := fun l hl => by
        by_cases hw : e.W l
        · exact d.2 l hw
        · rw [e.ok.out s l hw, e.ok.out s' l hw]; exact hs l (Or.inr hl)
      have d' := ih.dep _ _ agree
      simp only [runL]
      refine ⟨by rw [d.1, d'.1], fun l hl => ?_⟩
      by_cases hw : unionW es l
      · exact d'.2 l hw
      · rw [ih.out _ l hw, ih.out _ l hw]
        rcases hl with hl | hl
        · exact d.2 l hl
        · exact absurd hl hw

/-- `e` is independent of every expression in `es`. -/
def IndepAll (e : Ev) (es : List Ev) : Prop := ∀ e' ∈ es, Indep e.R e.W e'.R e'.W

def PairIndep : List Ev → Prop
  | [] => True
  | e :: es => IndepAll e es ∧ PairIndep es

theorem indep_union (e : Ev) : ∀ es : List Ev, IndepAll e es →
    Indep e.R e.W (unionR es) (unionW es)
  | [], _ => ⟨fun _ _ h => h, fun _ h => absurd h id, fun _ _ h => h⟩
  | e' :: es, h => by
    have ih := indep_union e es (fun x hx => h x (List.mem_cons_of_mem _ hx))
    have h0 := h e' (List.mem_cons_self ..)
    refine ⟨fun l hw hr => ?_, fun l hw hr => ?_, fun l hw hw' => ?_⟩
    · rcases hr with hr | hr
      · exact h0.1 l hw hr
      · exact ih.1 l hw hr
    · rcases hw with hw | hw
      · exact h0.2.1 l hw hr
      · exact ih.2.1 l hw hr
    · rcases hw' with hw' | hw'
      · exact h0.2.2 l hw hw'
      · exact ih.2.2 l hw hw'

/-- **Order independence.** Left-to-right and right-to-left evaluation of an argument list give
the same store and the same argument values when the arguments are pairwise independent. -/
theorem runL_eq_runR : ∀ (es : List Ev), PairIndep es → ∀ s, runL es s = runR es s
  | [], _, _ => rfl
  | e :: es, ⟨hall, hrest⟩, s => by
    have ih := runL_eq_runR es hrest
    have hc := lr_eq_rl e.f (runL es) e.R e.W (unionR es) (unionW es) e.ok (frame_runL es)
      (indep_union e es hall) s
    simp only [seqLR, seqRL, Prod.mk.injEq] at hc
    simp only [runL, runR, ← ih, Prod.mk.injEq, List.cons.injEq]
    exact ⟨hc.1, hc.2.1, hc.2.2⟩

/-! ## Counterexample: `f(x++, x)` with `x` at location 0 and initial value 1. -/

def postInc : Store → Store × Int := fun s => (upd s 0 (s 0 + 1), s 0)
def readX : Store → Store × Int := fun s => (s, s 0)

def sx : Store := fun l => if l = 0 then 1 else 0

theorem order_counterexample :
    (seqLR postInc readX sx).2 = (1, 2) ∧ (seqRL postInc readX sx).2 = (1, 1) := by
  simp [seqLR, seqRL, postInc, readX, sx, upd]

/-- The counterexample's frames: each reads location 0 and `x++` writes it. -/
theorem postInc_frame : Frame postInc (· = 0) (· = 0) :=
  ⟨fun s l hl => by simp [postInc, upd, hl],
   fun s s' h => ⟨by simp [postInc, h 0 rfl], fun l hl => by subst hl; simp [postInc, upd, h 0 rfl]⟩⟩

theorem readX_frame : Frame readX (· = 0) (fun _ => False) :=
  ⟨fun _ _ _ => rfl, fun s s' h => ⟨by simp [readX, h 0 rfl], fun _ hl => absurd hl id⟩⟩

theorem order_counterexample_dependent : ¬ Indep (· = 0) (· = 0) (· = 0) (fun _ => False) :=
  fun h => h.1 0 rfl rfl

end Slang.Param.Order

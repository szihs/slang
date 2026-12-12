/-
Copy-in/copy-out and by-reference agree for a call whose written-back argument places overlap
neither each other nor a global the callee touches, and whose `out` parameters are written
before they are read and by the end of the body (`copy_eq_ref`). One counterexample per dropped
condition follows.
-/
import Slang.Param.Core

namespace Slang.Param.Theorems
open Slang.Param.Core

/-- The relation between the copy-in/copy-out state `cs` and the by-reference state `rs` after
the same prefix of the body, `w` being the parameters written so far. -/
structure Inv (c : Call) (w : List Nat) (cs rs : Store × Store) : Prop where
  sto : ∀ l, (∀ i, Writes c i → c.args i ≠ l) → cs.2 l = rs.2 l
  wr : ∀ i, Writes c i → (c.mode i = .out → i ∈ w) → cs.1 i = rs.2 (c.args i)
  inn : ∀ i, i < c.n → c.mode i = .inn → cs.1 i = rs.1 i

theorem ev_agree (c : Call) (w : List Nat) (cs rs : Store × Store) (hI : Inv c w cs rs) :
    ∀ e : E, (∀ i ∈ parsOf e, i < c.n ∧ (c.mode i = .out → i ∈ w)) →
      (∀ l ∈ globsOfE e, ∀ i, Writes c i → c.args i ≠ l) →
      ev copyBind cs.1 cs.2 e = ev (refBind c) rs.1 rs.2 e
  | .lit _, _, _ => rfl
  | .rd (.par i), hp, _ => by
    have ⟨hn, ho⟩ := hp i (by simp [parsOf])
    simp only [ev, rdRef, copyBind, refBind]
    by_cases hm : c.mode i = .inn
    · simp [hm, hI.inn i hn hm]
    · have hW : Writes c i := ⟨hn, hm⟩
      simp [hn, hm, hI.wr i hW ho]
  | .rd (.glob l), _, hg => by
    simp only [ev, rdRef]
    exact hI.sto l (fun i hi => hg l (by simp [globsOfE]) i hi)
  | .add a b, hp, hg => by
    simp only [ev]
    rw [ev_agree c w cs rs hI a (fun i h => hp i (by simp [parsOf, h]))
          (fun l h => hg l (by simp [globsOfE, h])),
        ev_agree c w cs rs hI b (fun i h => hp i (by simp [parsOf, h]))
          (fun l h => hg l (by simp [globsOfE, h]))]
  | .mul a b, hp, hg => by
    simp only [ev]
    rw [ev_agree c w cs rs hI a (fun i h => hp i (by simp [parsOf, h]))
          (fun l h => hg l (by simp [globsOfE, h])),
        ev_agree c w cs rs hI b (fun i h => hp i (by simp [parsOf, h]))
          (fun l h => hg l (by simp [globsOfE, h]))]

theorem step_agree (c : Call) (hA : NoArgAlias c) (w : List Nat) (cs rs : Store × Store)
    (hI : Inv c w cs rs) (s : St)
    (hp : ∀ i ∈ parsOf s.e, i < c.n ∧ (c.mode i = .out → i ∈ w))
    (ht : ∀ i, s.t = .par i → i < c.n)
    (hg : ∀ l ∈ globsOfS s, ∀ i, Writes c i → c.args i ≠ l) :
    Inv c (nextW s w) (step copyBind cs s) (step (refBind c) rs s) := by
  have hv := ev_agree c w cs rs hI s.e hp (fun l h i hi => hg l (by simp [globsOfS, h]) i hi)
  rcases s with ⟨t, e⟩
  cases t with
  | par i =>
    have hn : i < c.n := ht i rfl
    simp only [step, nextW, copyBind, refBind] at hv ⊢
    by_cases hm : c.mode i = .inn
    · simp only [hm, ne_eq, not_true_eq_false, and_false, ↓reduceIte]
      refine ⟨fun l hl => hI.sto l hl, fun j hj ho => ?_, fun j hj hjm => ?_⟩
      · have hji : j ≠ i := fun h => hj.2 (h ▸ hm)
        simp only [upd_other _ _ _ _ hji]
        exact hI.wr j hj (fun h => by
          have := ho h
          simp only [List.mem_cons] at this
          rcases this with h' | h'
          · exact absurd h' hji
          · exact h')
      · by_cases hji : j = i
        · subst hji; simp [hv]
        · simp only [upd_other _ _ _ _ hji]; exact hI.inn j hj hjm
    · have hW : Writes c i := ⟨hn, hm⟩
      simp only [hn, ne_eq, hm, not_false_eq_true, and_self, ↓reduceIte]
      refine ⟨fun l hl => ?_, fun j hj ho => ?_, fun j hj hjm => ?_⟩
      · have : l ≠ c.args i := fun h => hl i hW h.symm
        simp only [upd_other _ _ _ _ this]
        exact hI.sto l hl
      · by_cases hji : j = i
        · subst hji; simp [hv]
        · have hne : c.args j ≠ c.args i := fun h => hji (hA j i hj hW h)
          simp only [upd_other _ _ _ _ hji, upd_other _ _ _ _ hne]
          exact hI.wr j hj (fun h => by
            have := ho h
            simp only [List.mem_cons] at this
            rcases this with h' | h'
            · exact absurd h' hji
            · exact h')
      · have hji : j ≠ i := fun h => hm (h ▸ hjm)
        simp only [upd_other _ _ _ _ hji]
        exact hI.inn j hj hjm
  | glob l =>
    have hl : ∀ i, Writes c i → c.args i ≠ l := fun i hi => hg l (by simp [globsOfS]) i hi
    simp only [step, nextW] at hv ⊢
    refine ⟨fun x hx => ?_, fun j hj ho => ?_, fun j hj hjm => hI.inn j hj hjm⟩
    · by_cases hxl : x = l
      · subst hxl; simp [hv]
      · simp only [upd_other _ _ _ _ hxl]; exact hI.sto x hx
    · simp only [upd_other _ _ _ _ (hl j hj)]
      exact hI.wr j hj ho

theorem exec_agree (c : Call) (hA : NoArgAlias c) :
    ∀ (body : List St) (w : List Nat) (cs rs : Store × Store),
      Inv c w cs rs →
      (∀ s ∈ body, (∀ i, s.t = .par i → i < c.n) ∧ ∀ i ∈ parsOf s.e, i < c.n) →
      (∀ l ∈ globsOf body, ∀ i, Writes c i → c.args i ≠ l) →
      OutsAssigned c w body →
      ∃ w', Inv c w' (exec copyBind cs body) (exec (refBind c) rs body) ∧
        (∀ i, i < c.n → c.mode i = .out → i ∈ w')
  | [], w, cs, rs, hI, _, _, hO => ⟨w, hI, hO⟩
  | s :: rest, w, cs, rs, hI, hWf, hg, hO => by
    have hs := hWf s (List.mem_cons_self ..)
    have hI' := step_agree c hA w cs rs hI s
      (fun i hi => ⟨hs.2 i hi, hO.1 i hi⟩) hs.1
      (fun l hl i hi => hg l (by simp [globsOf]; exact Or.inl hl) i hi)
    exact exec_agree c hA rest (nextW s w) _ _ hI'
      (fun s' h => hWf s' (List.mem_cons_of_mem _ h))
      (fun l hl i hi => hg l (by
        simp only [globsOf, List.flatMap_cons, List.mem_append] at hl ⊢
        exact Or.inr hl) i hi)
      hO.2

/-- A location no written-back parameter in `order` is bound to keeps its value. -/
theorem writeBack_other (c : Call) (loc : Store) (l : Nat) :
    ∀ (order : List Nat) (s : Store),
      (∀ i ∈ order, c.mode i ≠ .inn → c.args i ≠ l) → writeBack c loc order s l = s l
  | [], _, _ => rfl
  | j :: rest, s, h => by
    simp only [writeBack, List.foldl_cons]
    have ih := writeBack_other c loc l rest
      (if c.mode j = .inn then s else upd s (c.args j) (loc j))
      (fun i hi => h i (List.mem_cons_of_mem _ hi))
    simp only [writeBack] at ih
    rw [ih]
    by_cases hm : c.mode j = .inn
    · simp [hm]
    · have : l ≠ c.args j := fun e => h j (List.mem_cons_self ..) hm e.symm
      simp [hm, upd_other _ _ _ _ this]

/-- The location of the only written-back parameter `i` bound to it ends with `loc i`. -/
theorem writeBack_hit (c : Call) (loc : Store) (l i : Nat) (hm : c.mode i ≠ .inn)
    (hl : c.args i = l) :
    ∀ (order : List Nat) (s : Store), i ∈ order →
      (∀ j ∈ order, c.mode j ≠ .inn → c.args j = l → j = i) →
      writeBack c loc order s l = loc i
  | [], _, hi, _ => by simp at hi
  | j :: rest, s, hi, h => by
    simp only [writeBack, List.foldl_cons]
    by_cases hir : i ∈ rest
    · have := writeBack_hit c loc l i hm hl rest
        (if c.mode j = .inn then s else upd s (c.args j) (loc j)) hir
        (fun k hk => h k (List.mem_cons_of_mem _ hk))
      simpa [writeBack] using this
    · have hji : j = i := by
        rcases List.mem_cons.mp hi with h' | h'
        · exact h'.symm
        · exact absurd h' hir
      subst hji
      have := writeBack_other c loc l rest (upd s (c.args j) (loc j)) (fun k hk hkm e => by
        have := h k (List.mem_cons_of_mem _ hk) hkm e
        subst this; exact hir hk)
      simp only [writeBack] at this
      rw [if_neg hm, this, hl, upd_same]

/-- **Agreement.** Under (1) no two written-back arguments share a location, (2) no written-back
argument is a global the callee reads or writes, and (3) every `out` parameter is written before
it is read and by the end of the body, copy-in/copy-out and by-reference give the same store. -/
theorem copy_eq_ref (c : Call) (hA : NoArgAlias c) (hG : NoGlobalAlias c)
    (hWf : WellFormed c) (hO : OutsAssigned c [] c.body) (s0 : Store) :
    runCopy c s0 = runRef c s0 := by
  have hI : Inv c [] (copyEntry c s0, s0) (fun i => s0 (c.args i), s0) := by
    refine ⟨fun _ _ => rfl, fun i _ ho => ?_, fun i _ hm => ?_⟩
    · by_cases hmo : c.mode i = .out
      · exact absurd (ho hmo) (by simp)
      · simp [copyEntry, hmo]
    · simp [copyEntry, hm]
  obtain ⟨w', hI', hout⟩ := exec_agree c hA c.body [] _ _ hI hWf
    (fun l hl i hi e => hG i hi l hl e.symm) hO
  funext l
  simp only [runCopy, runRef]
  by_cases hex : ∃ i, Writes c i ∧ c.args i = l
  · obtain ⟨i, hW, hl⟩ := hex
    rw [writeBack_hit c _ l i hW.2 hl (List.range c.n) _ (List.mem_range.mpr hW.1)
      (fun j hj hjm e => hA j i ⟨List.mem_range.mp hj, hjm⟩ hW (e.trans hl.symm))]
    have := hI'.wr i hW (fun h => hout i hW.1 h)
    rw [this, hl]
  · rw [writeBack_other c _ l (List.range c.n) _
      (fun i hi hm e => hex ⟨i, ⟨List.mem_range.mp hi, hm⟩, e⟩)]
    exact hI'.sto l (fun i hi e => hex ⟨i, hi, e⟩)

/-- Write-back order does not matter under the same conditions. -/
theorem copy_eq_copyRL (c : Call) (hA : NoArgAlias c) (s0 : Store) :
    runCopy c s0 = runCopyRL c s0 := by
  funext l
  simp only [runCopy, runCopyRL]
  by_cases hex : ∃ i, Writes c i ∧ c.args i = l
  · obtain ⟨i, hW, hl⟩ := hex
    have hu : ∀ order : List Nat, (∀ j, j ∈ order ↔ j < c.n) → ∀ s,
        writeBack c (exec copyBind (copyEntry c s0, s0) c.body).1 order s l
          = (exec copyBind (copyEntry c s0, s0) c.body).1 i := fun order ho s =>
      writeBack_hit c _ l i hW.2 hl order s ((ho i).mpr hW.1)
        (fun j hj hjm e => hA j i ⟨(ho j).mp hj, hjm⟩ hW (e.trans hl.symm))
    rw [hu _ (fun j => List.mem_range), hu _ (fun j => by simp)]
  · have hu : ∀ order : List Nat, (∀ j, j ∈ order ↔ j < c.n) → ∀ s,
        writeBack c (exec copyBind (copyEntry c s0, s0) c.body).1 order s l = s l :=
      fun order ho s => writeBack_other c _ l order s
        (fun i hi hm e => hex ⟨i, ⟨(ho i).mp hi, hm⟩, e⟩)
    rw [hu _ (fun j => List.mem_range), hu _ (fun j => by simp)]

/-! ## Counterexamples: each condition dropped alone

Locations: 0 is the caller's `x`, 1 a second variable. -/

def s0 : Store := fun l => if l = 0 then 1 else 0

/-- (1) dropped: `two(x, x)` with `void two(inout int a, inout int b) { a = a + 1; b = b * 10; }`.
Copy-in/copy-out: 10 (left-to-right write-back) or 2 (right-to-left); by reference: 20. -/
def cTwo : Call where
  n := 2
  mode := fun _ => .inout
  args := fun _ => 0
  body := [⟨.par 0, .add (.rd (.par 0)) (.lit 1)⟩, ⟨.par 1, .mul (.rd (.par 1)) (.lit 10)⟩]

theorem two_inout_same_var :
    runCopy cTwo s0 0 = 10 ∧ runCopyRL cTwo s0 0 = 2 ∧ runRef cTwo s0 0 = 20 := by decide

theorem two_inout_only_alias : ¬ NoArgAlias cTwo := fun h => by
  have := h 0 1 ⟨by decide, by decide⟩ ⟨by decide, by decide⟩ rfl
  exact absurd this (by decide)
theorem two_inout_other_conditions :
    NoGlobalAlias cTwo ∧ WellFormed cTwo ∧ OutsAssigned cTwo [] cTwo.body := by
  refine ⟨fun _ _ l hl => by simp [globsOf, cTwo, globsOfS, globsOfE] at hl, ?_, ?_⟩
  · intro s hs; simp [cTwo] at hs
    rcases hs with rfl | rfl <;> simp [parsOf, cTwo]
  · simp [OutsAssigned, cTwo, parsOf]

/-- (2) dropped: global `g` (location 0) passed as `inout` to
`int gl(inout int p) { p = 5; g = g + 1; }`. Copy: 5 (the write-back of `p` overwrites the
callee's `g = g + 1`). Reference: 6. -/
def cGlob : Call where
  n := 1
  mode := fun _ => .inout
  args := fun _ => 0
  body := [⟨.par 0, .lit 5⟩, ⟨.glob 0, .add (.rd (.glob 0)) (.lit 1)⟩]

theorem global_inout :
    runCopy cGlob s0 0 = 5 ∧ runRef cGlob s0 0 = 6 := by decide

theorem global_inout_only_alias :
    NoArgAlias cGlob ∧ ¬ NoGlobalAlias cGlob ∧ WellFormed cGlob ∧
      OutsAssigned cGlob [] cGlob.body := by
  refine ⟨fun i j hi hj _ => by have := hi.1; have := hj.1; simp [cGlob] at *; omega,
    fun h => h 0 ⟨by decide, by decide⟩ 0 (by simp [globsOf, globsOfS, globsOfE, cGlob]) rfl,
    ?_, ?_⟩
  · intro s hs; simp [cGlob] at hs
    rcases hs with rfl | rfl <;> simp [parsOf, cGlob]
  · simp [OutsAssigned, cGlob, parsOf]

/-- (3a) dropped: `out` parameter never written. Copy writes back the slot's initial value
(here 0; no document fixes it); reference leaves the caller's 1. -/
def cOutUnwritten : Call where
  n := 1
  mode := fun _ => .out
  args := fun _ => 0
  body := []

theorem out_unwritten : runCopy cOutUnwritten s0 0 = 0 ∧ runRef cOutUnwritten s0 0 = 1 := by
  decide

theorem out_unwritten_only_assign :
    NoArgAlias cOutUnwritten ∧ NoGlobalAlias cOutUnwritten ∧ WellFormed cOutUnwritten ∧
      ¬ OutsAssigned cOutUnwritten [] cOutUnwritten.body := by
  refine ⟨fun i j hi hj _ => by have := hi.1; have := hj.1; simp [cOutUnwritten] at *; omega,
    fun _ _ l hl => by simp [globsOf, cOutUnwritten] at hl,
    fun s hs => by simp [cOutUnwritten] at hs,
    fun h => by have := h 0 (by decide) rfl; simp at this⟩

/-- (3b) dropped: `out` parameter read before written: `o = o + 1`. Copy: 1; reference: 2. -/
def cOutRead : Call where
  n := 1
  mode := fun _ => .out
  args := fun _ => 0
  body := [⟨.par 0, .add (.rd (.par 0)) (.lit 1)⟩]

theorem out_read_first : runCopy cOutRead s0 0 = 1 ∧ runRef cOutRead s0 0 = 2 := by decide

theorem out_read_first_only_assign :
    NoArgAlias cOutRead ∧ NoGlobalAlias cOutRead ∧ WellFormed cOutRead ∧
      ¬ OutsAssigned cOutRead [] cOutRead.body := by
  refine ⟨fun i j hi hj _ => by have := hi.1; have := hj.1; simp [cOutRead] at *; omega,
    fun _ _ l hl => by simp [globsOf, globsOfS, globsOfE, cOutRead] at hl,
    fun s hs => by simp [cOutRead] at hs; subst hs; simp [parsOf, cOutRead], ?_⟩
  intro h
  have := h.1 0 (by simp [cOutRead, parsOf]) rfl
  simp at this

/-! ## `in` parameters

An `in` argument that aliases an `inout` argument, or a global the callee writes, changes nothing
in either meaning above: both copy `in`. A compiler that passes `in` by reference (a borrow) gives
a third answer. Consider `int f(int a, inout int b) { b = 100; return a; }` called as `f(y, y)`
with the result stored at location 1: copy and reference give 1, a borrowed `in` gives 100. -/
def cInInout : Call where
  n := 2
  mode := fun i => if i = 0 then .inn else .inout
  args := fun i => if i = 2 then 1 else 0
  body := [⟨.par 1, .lit 100⟩, ⟨.par 2, .rd (.par 0)⟩]

/-- The "return value" is modelled as a third, `inout`, parameter bound to location 1. -/
def cInInout' : Call := { cInInout with n := 3 }

theorem in_inout_alias :
    runCopy cInInout' s0 1 = 1 ∧ runRef cInInout' s0 1 = 1 ∧ runBorrow cInInout' s0 1 = 100 := by
  decide

/-- Writing an `in` parameter is never visible to the caller, in either meaning, as long as the
argument is not also bound to a written-back parameter or written as a global. -/
theorem in_write_invisible (c : Call) (i : Nat) (hn : i < c.n) (hm : c.mode i = .inn)
    (hA : ∀ j, Writes c j → c.args j ≠ c.args i)
    (hG : ∀ s ∈ c.body, s.t ≠ .glob (c.args i)) (s0 : Store) :
    runRef c s0 (c.args i) = s0 (c.args i) := by
  have _ := hn; have _ := hm
  simp only [runRef, exec]
  suffices ∀ (body : List St) (st : Store × Store), (∀ s ∈ body, s.t ≠ .glob (c.args i)) →
      (body.foldl (step (refBind c)) st).2 (c.args i) = st.2 (c.args i) from
    this c.body _ hG
  intro body
  induction body with
  | nil => intro _ _; rfl
  | cons s rest ih =>
    intro st hs
    simp only [List.foldl_cons]
    rw [ih _ (fun s' h => hs s' (List.mem_cons_of_mem _ h))]
    rcases s with ⟨t, e⟩
    have ht := hs ⟨t, e⟩ (List.mem_cons_self ..)
    cases t with
    | par j =>
      by_cases hj : j < c.n ∧ c.mode j ≠ .inn
      · simp only [step, refBind, if_pos hj]
        exact upd_other _ _ _ _ (fun e => hA j hj e.symm)
      · simp [step, refBind, hj]
    | glob l =>
      simp only [step]
      exact upd_other _ _ _ _ (fun e => ht (by rw [e]))

end Slang.Param.Theorems

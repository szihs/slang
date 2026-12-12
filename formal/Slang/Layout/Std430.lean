/-
The front-end std430 rules and the IR std430 rules agree.

The two C++ implementations do not compute the same numbers. The front end
(`Std430LayoutRulesImpl`) rounds the size of every array, matrix and struct up
to its alignment. The IR rules (`Std430LayoutRules`) keep the unrounded size
and instead round the offset of whatever field comes next.

`std430_agree` proves that, for every well-formed type, the two give the same
alignment, and the front-end size is the IR size rounded up when the type is
an array, matrix or struct. `std430_offsets_agree` and `std430_stride_agree`
conclude that every field offset and every array stride is the same.
-/
import Slang.Layout.Theorems

namespace Slang.Layout

/-! ### Powers of two -/

def Pow2 (a : Nat) : Prop := ∃ k, a = 2 ^ k

theorem Pow2.pos {a : Nat} (h : Pow2 a) : 0 < a := by
  obtain ⟨k, rfl⟩ := h
  exact Nat.two_pow_pos k

theorem Pow2.mul {a b : Nat} (ha : Pow2 a) (hb : Pow2 b) : Pow2 (a * b) := by
  obtain ⟨k, rfl⟩ := ha
  obtain ⟨l, rfl⟩ := hb
  exact ⟨k + l, (Nat.pow_add 2 k l).symm⟩

theorem Pow2.max {a b : Nat} (ha : Pow2 a) (hb : Pow2 b) : Pow2 (max a b) := by
  rcases Nat.le_total a b with h | h
  · rw [Nat.max_eq_right h]; exact hb
  · rw [Nat.max_eq_left h]; exact ha

theorem Pow2.dvd_of_le {a b : Nat} (ha : Pow2 a) (hb : Pow2 b) (h : a ≤ b) : a ∣ b := by
  obtain ⟨k, rfl⟩ := ha
  obtain ⟨l, rfl⟩ := hb
  exact Nat.pow_dvd_pow 2 ((Nat.pow_le_pow_iff_right (by decide)).mp h)

theorem scalar_pow2 (s : Scalar) : Pow2 (scalarSize 4 s) := by
  cases s
  all_goals first | exact ⟨0, rfl⟩ | exact ⟨1, rfl⟩ | exact ⟨2, rfl⟩ | exact ⟨3, rfl⟩

/-! ### Vectors

The front end aligns a vector to its size rounded up to a power of two. The
IR rules align it to the element size times 1, 2, 4 or 4. For the twelve
scalar types and one to four components these are the same number. -/

theorem vector_align_eq (s : Scalar) {n : Nat} (h1 : 1 ≤ n) (h4 : n ≤ 4) :
    FrontEnd.roundUpToPow2 (scalarSize 4 s * n) =
      scalarSize 4 s * (if n == 3 then 4 else n) := by
  have : n = 1 ∨ n = 2 ∨ n = 3 ∨ n = 4 := by omega
  rcases this with rfl | rfl | rfl | rfl <;> cases s <;> decide

theorem vector_align_pow2 (s : Scalar) {n : Nat} (h1 : 1 ≤ n) (h4 : n ≤ 4) :
    Pow2 (scalarSize 4 s * (if n == 3 then 4 else n)) := by
  apply Pow2.mul (scalar_pow2 s)
  have : n = 1 ∨ n = 2 ∨ n = 3 ∨ n = 4 := by omega
  rcases this with rfl | rfl | rfl | rfl
  · exact ⟨0, rfl⟩
  · exact ⟨1, rfl⟩
  · exact ⟨2, rfl⟩
  · exact ⟨2, rfl⟩

/-! ### The relation between the two layouts of one type -/

/-- `Rel composite F I`: how the front-end layout `F` of a type relates to its
IR layout `I`. `composite` says whether the type is an array, matrix or struct. -/
structure Rel (composite : Bool) (F I : SizeAlign) : Prop where
  align : F.align = I.align
  size : F.size = if composite then alignUp I.size I.align else I.size
  pow2 : Pow2 I.align
  pos : 0 < I.size

theorem Rel.stride {c : Bool} {F I : SizeAlign} (h : Rel c F I) :
    alignUp F.size F.align = alignUp I.size I.align := by
  rw [h.align, h.size]
  cases c
  · rfl
  · exact alignUp_of_dvd h.pow2.pos (alignUp_dvd _ _)

theorem Rel.size_pos {c : Bool} {F I : SizeAlign} (h : Rel c F I) : 0 < F.size := by
  rw [h.size]
  cases c
  · exact h.pos
  · exact Nat.lt_of_lt_of_le h.pos (le_alignUp _ h.pow2.pos)

/-! ### Arrays and matrices -/

theorem array_rel {c : Bool} {F I : SizeAlign} (h : Rel c F I) {n : Nat} (hn : 1 ≤ n) :
    Rel true (FrontEnd.std430.array F n).1 (IR.arrayOf IR.std430 I n) := by
  have ha := h.pow2.pos
  have hn0 : (n == 0) = false := by
    simp; omega
  have hF : (FrontEnd.std430.array F n).1 =
      ⟨alignUp (alignUp F.size F.align * (n - 1) + F.size) F.align, F.align⟩ := by
    show (FrontEnd.glslArray F n).1 = _
    simp [FrontEnd.glslArray, FrontEnd.defaultArray, hn0]
  have hI : IR.arrayOf IR.std430 I n = ⟨alignUp I.size I.align * (n - 1) + I.size, I.align⟩ := by
    simp [IR.arrayOf, hn0, IR.std430, SizeAlign.stride]
  rw [hF, hI]
  refine ⟨h.align, ?_, h.pow2, ?_⟩
  · have hd : I.align ∣ alignUp I.size I.align * (n - 1) :=
      Nat.dvd_trans (alignUp_dvd _ _) (Nat.dvd_mul_right _ _)
    simp only [ite_true]
    rw [h.stride, h.align, alignUp_add_of_dvd ha hd, alignUp_add_of_dvd ha hd]
    congr 1
    have := h.stride
    rwa [h.align] at this
  · show 0 < alignUp I.size I.align * (n - 1) + I.size
    have := h.pos
    omega

/-! ### Structs -/

/-- Front-end field layouts paired with IR field layouts, each pair related. -/
def RelList : List SizeAlign → List (SizeAlign × Bool) → Prop
  | [], [] => True
  | F :: Fs, (I, c) :: Is => Rel c F I ∧ RelList Fs Is
  | _, _ => False

/-- Where the IR rules would put the next field after all of `fields`, before
rounding it to its own alignment. -/
def nextStart : (cur : Nat) → (lastComposite : Bool) → (lastAlign : Nat) →
    List (SizeAlign × Bool) → Nat
  | cur, lc, la, [] => IR.std430.adjustOffset cur 0 lc la
  | cur, lc, la, (f, comp) :: fs =>
      nextStart (IR.place IR.std430 cur lc la f + f.size) comp f.align fs

theorem adjust_eq (cur size : Nat) (lc : Bool) (la : Nat) :
    IR.std430.adjustOffset cur size lc la = if lc then alignUp cur la else cur := rfl

/-- The loop invariant: the front end's running size equals where the IR rules
would start the next field. -/
theorem loop_agree :
    ∀ (Is : List (SizeAlign × Bool)) (Fs : List SizeAlign) (s : SizeAlign) (cur : Nat)
      (lc : Bool) (la : Nat),
      RelList Fs Is → 1 ≤ s.align → s.size = IR.std430.adjustOffset cur 0 lc la →
      (FrontEnd.addFields FrontEnd.std430 s Fs).1 = IR.fieldOffsets IR.std430 cur lc la Is ∧
      (FrontEnd.addFields FrontEnd.std430 s Fs).2.size = nextStart cur lc la Is ∧
      (FrontEnd.addFields FrontEnd.std430 s Fs).2.align = max s.align (IR.fieldsAlign Is)
  | [], [], s, cur, lc, la, _, hs, hsz => by
      simp [FrontEnd.addFields, IR.fieldOffsets, nextStart, IR.fieldsAlign, hsz]
      omega
  | [], _ :: _, _, _, _, _, h, _, _ => by simp [RelList] at h
  | _ :: _, [], _, _, _, _, h, _, _ => by simp [RelList] at h
  | (I, c) :: Is, F :: Fs, s, cur, lc, la, h, hs, hsz => by
      obtain ⟨hrel, hrest⟩ := h
      have ha := hrel.pow2.pos
      have hF0 : (F.size == 0) = false := by
        have := hrel.size_pos
        simp; omega
      -- both sides place the field at the same offset
      have hplace : alignUp s.size F.align = IR.place IR.std430 cur lc la I := by
        rw [IR.place, adjust_eq, hsz, adjust_eq, hrel.align]
      -- and afterwards the invariant holds again
      have hnext : alignUp s.size F.align + F.size =
          IR.std430.adjustOffset (IR.place IR.std430 cur lc la I + I.size) 0 c I.align := by
        rw [adjust_eq, ← hplace, hrel.size]
        cases c
        · rfl
        · simp only [ite_true]
          rw [hrel.align, alignUp_add_of_dvd ha (alignUp_dvd _ _)]
      have ih := loop_agree Is Fs ⟨alignUp s.size F.align + F.size, max s.align F.align⟩
        (IR.place IR.std430 cur lc la I + I.size) c I.align hrest
        (Nat.le_trans hs (Nat.le_max_left ..)) hnext
      have hadd : FrontEnd.std430.addField s F =
          (alignUp s.size F.align, ⟨alignUp s.size F.align + F.size, max s.align F.align⟩) := rfl
      have hcons : FrontEnd.addFields FrontEnd.std430 s (F :: Fs) =
          (alignUp s.size F.align ::
              (FrontEnd.addFields FrontEnd.std430
                ⟨alignUp s.size F.align + F.size, max s.align F.align⟩ Fs).1,
            (FrontEnd.addFields FrontEnd.std430
                ⟨alignUp s.size F.align + F.size, max s.align F.align⟩ Fs).2) := by
        simp [FrontEnd.addFields, hF0, hadd]
      rw [hcons]
      simp only [IR.fieldOffsets, nextStart, IR.fieldsAlign]
      refine ⟨?_, ih.2.1, ?_⟩
      · rw [ih.1, hplace]
      · rw [ih.2.2]
        simp only [hrel.align, Nat.max_assoc]

theorem fieldsAlign_pow2 :
    ∀ (Is : List (SizeAlign × Bool)), (∀ f ∈ Is, Pow2 f.1.align) → Pow2 (IR.fieldsAlign Is)
  | [], _ => ⟨0, rfl⟩
  | (f, c) :: fs, h =>
      Pow2.max (h (f, c) (List.mem_cons_self ..))
        (fieldsAlign_pow2 fs fun g hg => h g (List.mem_cons_of_mem _ hg))

theorem le_fieldsAlign :
    ∀ (Is : List (SizeAlign × Bool)) (f : SizeAlign × Bool), f ∈ Is → f.1.align ≤ IR.fieldsAlign Is
  | (g, c) :: fs, f, hf => by
      simp only [IR.fieldsAlign]
      rcases List.mem_cons.mp hf with rfl | hf
      · exact Nat.le_max_left ..
      · exact Nat.le_trans (le_fieldsAlign fs f hf) (Nat.le_max_right ..)

/-- Rounding the struct to its alignment hides the difference between where the
last field ends and where the next one would start. -/
theorem nextStart_round (A : Nat) (hA : 0 < A) :
    ∀ (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      (lc = true → 0 < la ∧ la ∣ A) → (∀ f ∈ Is, 0 < f.1.align ∧ f.1.align ∣ A) →
      alignUp (nextStart cur lc la Is) A = alignUp (IR.fieldsEnd IR.std430 cur lc la Is) A
  | [], cur, lc, la, hl, _ => by
      simp only [nextStart, IR.fieldsEnd, adjust_eq]
      cases lc
      · rfl
      · obtain ⟨h1, h2⟩ := hl rfl
        simp only [ite_true]
        exact alignUp_alignUp_of_dvd h1 hA h2 cur
  | (f, c) :: fs, cur, lc, la, _, hfs => by
      simp only [nextStart, IR.fieldsEnd]
      exact nextStart_round A hA fs _ c f.align
        (fun _ => hfs (f, c) (List.mem_cons_self ..))
        (fun g hg => hfs g (List.mem_cons_of_mem _ hg))

theorem le_fieldsEnd :
    ∀ (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      (0 < la ∨ cur = 0) → (∀ f ∈ Is, 0 < f.1.align) →
      cur ≤ IR.fieldsEnd IR.std430 cur lc la Is
  | [], _, _, _, _, _ => Nat.le_refl _
  | (f, c) :: fs, cur, lc, la, h, hfs => by
      have hf : 0 < f.align := hfs (f, c) (List.mem_cons_self ..)
      have h1 : cur ≤ IR.place IR.std430 cur lc la f :=
        Nat.le_trans (IR.std430_forward cur f.size lc la h) (le_alignUp _ hf)
      have h2 := le_fieldsEnd fs (IR.place IR.std430 cur lc la f + f.size) c f.align (Or.inl hf)
        (fun g hg => hfs g (List.mem_cons_of_mem _ hg))
      simp only [IR.fieldsEnd]
      omega

theorem relList_pow2 :
    ∀ (Fs : List SizeAlign) (Is : List (SizeAlign × Bool)), RelList Fs Is →
      ∀ f ∈ Is, Pow2 f.1.align ∧ 0 < f.1.size
  | [], [], _ => by simp
  | [], _ :: _, h => by simp [RelList] at h
  | _ :: _, [], h => by simp [RelList] at h
  | F :: Fs, (I, c) :: Is, h => by
      intro f hf
      rcases List.mem_cons.mp hf with rfl | hf
      · exact ⟨h.1.pow2, h.1.pos⟩
      · exact relList_pow2 Fs Is h.2 f hf

theorem struct_rel {Fs : List SizeAlign} {Is : List (SizeAlign × Bool)} (h : RelList Fs Is)
    (hne : Is ≠ []) :
    Rel true (FrontEnd.structOf FrontEnd.std430 Fs).total (IR.structOf IR.std430 Is).total ∧
    (FrontEnd.structOf FrontEnd.std430 Fs).offsets = (IR.structOf IR.std430 Is).offsets := by
  have hfacts := relList_pow2 Fs Is h
  have hloop := loop_agree Is Fs ⟨0, 1⟩ 0 false 0 h (Nat.le_refl 1) rfl
  have hApow := fieldsAlign_pow2 Is fun f hf => (hfacts f hf).1
  have hA := hApow.pos
  have hmax : max 1 (IR.fieldsAlign Is) = IR.fieldsAlign Is := Nat.max_eq_right hA
  have hround := nextStart_round (IR.fieldsAlign Is) hA Is 0 false 0 (by simp)
    (fun f hf => ⟨(hfacts f hf).1.pos,
      Pow2.dvd_of_le (hfacts f hf).1 hApow (le_fieldsAlign Is f hf)⟩)
  have hF : FrontEnd.structOf FrontEnd.std430 Fs =
      { offsets := (FrontEnd.addFields FrontEnd.std430 ⟨0, 1⟩ Fs).1
        total := ⟨alignUp (FrontEnd.addFields FrontEnd.std430 ⟨0, 1⟩ Fs).2.size
                    (FrontEnd.addFields FrontEnd.std430 ⟨0, 1⟩ Fs).2.align,
                  (FrontEnd.addFields FrontEnd.std430 ⟨0, 1⟩ Fs).2.align⟩ } := rfl
  have hI : IR.structOf IR.std430 Is =
      { offsets := IR.fieldOffsets IR.std430 0 false 0 Is
        total := ⟨IR.fieldsEnd IR.std430 0 false 0 Is, IR.fieldsAlign Is⟩ } := rfl
  rw [hF, hI]
  refine ⟨⟨?_, ?_, hApow, ?_⟩, hloop.1⟩
  · show (FrontEnd.addFields FrontEnd.std430 ⟨0, 1⟩ Fs).2.align = IR.fieldsAlign Is
    rw [hloop.2.2, hmax]
  · show alignUp _ _ = if true then alignUp _ _ else _
    simp only [ite_true]
    rw [hloop.2.1, hloop.2.2, hmax, hround]
  · show 0 < IR.fieldsEnd IR.std430 0 false 0 Is
    cases Is with
    | nil => exact absurd rfl hne
    | cons f fs =>
      obtain ⟨f, c⟩ := f
      have hf := hfacts (f, c) (List.mem_cons_self ..)
      have := le_fieldsEnd fs (IR.place IR.std430 0 false 0 f + f.size) c f.align
        (Or.inl hf.1.pos) (fun g hg => (hfacts g (List.mem_cons_of_mem _ hg)).1.pos)
      have hpos : 0 < f.size := hf.2
      simp only [IR.fieldsEnd]
      omega

/-! ### Every well-formed type -/

theorem scalar_rel (s : Scalar) : Rel false (scalarLayout 4 s) (scalarLayout 4 s) :=
  ⟨rfl, rfl, scalar_pow2 s, (scalar_pow2 s).pos⟩

theorem vector_rel (s : Scalar) {n : Nat} (h1 : 1 ≤ n) (h4 : n ≤ 4) :
    Rel false (FrontEnd.std430.vector s (scalarLayout 4 s) n)
      (IR.std430.vector (scalarLayout 4 s) n) := by
  refine ⟨vector_align_eq s h1 h4, rfl, vector_align_pow2 s h1 h4, ?_⟩
  show 0 < scalarSize 4 s * n
  exact Nat.mul_pos (scalar_pow2 s).pos h1

mutual
/-- For every well-formed type, the front-end and IR std430 rules agree on the
alignment, and the front-end size is the IR size, rounded up to the alignment
when the type is an array, matrix or struct. -/
theorem std430_agree (colMajor : Bool) :
    ∀ t : Ty, t.WF →
      Rel t.isComposite (FrontEnd.layout FrontEnd.std430 colMajor t)
        (IR.layout IR.std430 colMajor t)
  | .scalar s, _ => by
      simp only [FrontEnd.layout, IR.layout, Ty.isComposite]
      exact scalar_rel s
  | .vector s n, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout, Ty.isComposite]
      exact vector_rel s h.1 h.2
  | .matrix s rows cols, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout, Ty.isComposite]
      cases colMajor
      · exact array_rel (vector_rel s h.2.1 h.2.2) h.1.1
      · exact array_rel (vector_rel s h.1.1 h.1.2) h.2.1
  | .array e n, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout, Ty.isComposite]
      exact array_rel (std430_agree colMajor e h.2) h.1
  | .struct fs, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout, Ty.isComposite]
      have hne : IR.layoutFields IR.std430 colMajor fs ≠ [] := by
        cases fs with
        | nil => exact absurd rfl h.1
        | cons f fs => simp [IR.layoutFields]
      exact (struct_rel (std430_fields_agree colMajor fs h.2) hne).1

theorem std430_fields_agree (colMajor : Bool) :
    ∀ fs : List Ty, Ty.WFList fs →
      RelList (FrontEnd.layoutFields FrontEnd.std430 colMajor fs)
        (IR.layoutFields IR.std430 colMajor fs)
  | [], _ => by simp [FrontEnd.layoutFields, IR.layoutFields, RelList]
  | f :: fs, h => by
      simp only [Ty.WFList] at h
      simp only [FrontEnd.layoutFields, IR.layoutFields, RelList]
      exact ⟨std430_agree colMajor f h.1, std430_fields_agree colMajor fs h.2⟩
end

/-- The reflection API and the SPIR-V emitter report the same offset for every
field of every well-formed struct under std430. -/
theorem std430_offsets_agree (colMajor : Bool) (fields : List Ty)
    (h : (Ty.struct fields).WF) :
    (FrontEnd.structLayout FrontEnd.std430 colMajor fields).offsets =
      (IR.structLayout IR.std430 colMajor fields).offsets := by
  simp only [Ty.WF] at h
  have hne : IR.layoutFields IR.std430 colMajor fields ≠ [] := by
    cases fields with
    | nil => exact absurd rfl h.1
    | cons f fs => simp [IR.layoutFields]
  exact (struct_rel (std430_fields_agree colMajor fields h.2) hne).2

/-- The reflection API and the SPIR-V emitter report the same stride for every
array of a well-formed element type under std430. -/
theorem std430_stride_agree (colMajor : Bool) (elem : Ty) (h : elem.WF) :
    FrontEnd.arrayStride FrontEnd.std430 (FrontEnd.layout FrontEnd.std430 colMajor elem) =
      IR.arrayStride IR.std430 (IR.layout IR.std430 colMajor elem) := by
  have hrel := std430_agree colMajor elem h
  show (FrontEnd.glslArray _ 1).2 = SizeAlign.stride _
  simp only [FrontEnd.glslArray, FrontEnd.defaultArray, SizeAlign.stride]
  exact hrel.stride

end Slang.Layout

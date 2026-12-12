/-
The front-end std140 rules and the IR std140 rules agree.

Both rule sets share their vector layout, their struct-field placement and
their `adjustOffset` with std430; they differ from std430 only in rounding the
alignment of arrays, matrices and structs up to 16. We therefore reuse the
std430 relation `Rel` and the std430 struct loop (`loop_agree`,
`nextStart_round`): the loop only consults `addField` and `adjustOffset`, which
are the same functions under std140 (`addFields_std140`, `fieldOffsets_std140`,
`fieldsEnd_std140`).

`std140_agree` proves that, for every well-formed type, the two give the same
alignment and related sizes. `std140_offsets_agree` and `std140_stride_agree`
conclude that every field offset and every array stride is the same.

The file also holds general lemmas used by the D3D constant-buffer and C/CPU
proofs (`fieldOffsets_congr`, `fieldsEnd_congr`, `le_fieldsEnd_of_forward`).
-/
import Slang.Layout.Std430

namespace Slang.Layout

/-! ### Rule-independent facts about the IR struct loop -/

/-- The IR struct loop consults a rule set only through `adjustOffset`. -/
theorem IR.fieldOffsets_congr {r r' : IR.Rules} (h : r.adjustOffset = r'.adjustOffset) :
    ∀ (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      IR.fieldOffsets r cur lc la Is = IR.fieldOffsets r' cur lc la Is
  | [], _, _, _ => rfl
  | (f, c) :: fs, cur, lc, la => by
      simp only [IR.fieldOffsets, IR.place, h]
      rw [IR.fieldOffsets_congr h fs]

theorem IR.fieldsEnd_congr {r r' : IR.Rules} (h : r.adjustOffset = r'.adjustOffset) :
    ∀ (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      IR.fieldsEnd r cur lc la Is = IR.fieldsEnd r' cur lc la Is
  | [], _, _, _ => rfl
  | (f, c) :: fs, cur, lc, la => by
      simp only [IR.fieldsEnd, IR.place, h]
      rw [IR.fieldsEnd_congr h fs]

/-- Under any rule set that never moves a field backwards, a struct ends no
earlier than where its loop started. -/
theorem IR.le_fieldsEnd_of_forward {r : IR.Rules} (hr : r.Forward) :
    ∀ (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      (0 < la ∨ cur = 0) → (∀ f ∈ Is, 0 < f.1.align) →
      cur ≤ IR.fieldsEnd r cur lc la Is
  | [], _, _, _, _, _ => Nat.le_refl _
  | (f, c) :: fs, cur, lc, la, h, hfs => by
      have hf : 0 < f.align := hfs (f, c) (List.mem_cons_self ..)
      have h1 : cur ≤ IR.place r cur lc la f :=
        Nat.le_trans (hr cur f.size lc la h) (le_alignUp _ hf)
      have h2 := IR.le_fieldsEnd_of_forward hr fs (IR.place r cur lc la f + f.size) c f.align
        (Or.inl hf) (fun g hg => hfs g (List.mem_cons_of_mem _ hg))
      simp only [IR.fieldsEnd]
      omega

/-- A struct with a field of non-zero size has non-zero size. -/
theorem IR.fieldsEnd_pos {r : IR.Rules} (hr : r.Forward) (f : SizeAlign × Bool)
    (fs : List (SizeAlign × Bool)) (hpos : 0 < f.1.size)
    (hal : ∀ g ∈ f :: fs, 0 < g.1.align) :
    0 < IR.fieldsEnd r 0 false 0 (f :: fs) := by
  obtain ⟨f, c⟩ := f
  have hf := hal (f, c) (List.mem_cons_self ..)
  have := IR.le_fieldsEnd_of_forward hr fs (IR.place r 0 false 0 f + f.size) c f.align
    (Or.inl hf) (fun g hg => hal g (List.mem_cons_of_mem _ hg))
  simp only [IR.fieldsEnd]
  simp only at hpos
  omega

/-! ### Rounding to a power of two -/

theorem pow2_16 : Pow2 16 := ⟨4, rfl⟩

/-- Rounding a power of two up to a multiple of 16 is taking the larger of the two. -/
theorem alignUp_16_of_pow2 {a : Nat} (h : Pow2 a) : alignUp a 16 = max 16 a := by
  rcases Nat.le_total a 16 with hle | hle
  · rw [Nat.max_eq_left hle]
    apply Nat.le_antisymm
    · exact alignUp_le_of_dvd (by decide) (Nat.dvd_refl 16) hle
    · have hpos := Nat.lt_of_lt_of_le h.pos (le_alignUp a (by decide : 0 < 16))
      obtain ⟨k, hk⟩ := alignUp_dvd a 16
      rw [hk] at hpos ⊢
      have : 0 < k := Nat.pos_of_mul_pos_left hpos
      omega
  · rw [Nat.max_eq_right hle]
    exact alignUp_of_dvd (by decide) (Pow2.dvd_of_le pow2_16 h hle)

/-- If two layouts are related, rounding their sizes to any power of two at least
as large as the alignment gives the same number. -/
theorem Rel.alignUp_eq {c : Bool} {F I : SizeAlign} (h : Rel c F I) {B : Nat} (hB : Pow2 B)
    (hle : I.align ≤ B) : alignUp F.size B = alignUp I.size B := by
  rw [h.size]
  cases c
  · rfl
  · exact alignUp_alignUp_of_dvd h.pow2.pos hB.pos (Pow2.dvd_of_le h.pow2 hB hle) _

/-! ### The std140 loops are the std430 loops -/

theorem addFields_std140 :
    ∀ (s : SizeAlign) (Fs : List SizeAlign),
      FrontEnd.addFields FrontEnd.std140 s Fs = FrontEnd.addFields FrontEnd.std430 s Fs
  | _, [] => rfl
  | s, f :: fs => by
      simp only [FrontEnd.addFields]
      rw [addFields_std140 s fs, addFields_std140 (FrontEnd.std140.addField s f).2 fs]
      rfl

theorem fieldOffsets_std140 (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat) :
    IR.fieldOffsets IR.std140 cur lc la Is = IR.fieldOffsets IR.std430 cur lc la Is :=
  IR.fieldOffsets_congr (r := IR.std140) (r' := IR.std430) rfl Is cur lc la

theorem fieldsEnd_std140 (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat) :
    IR.fieldsEnd IR.std140 cur lc la Is = IR.fieldsEnd IR.std430 cur lc la Is :=
  IR.fieldsEnd_congr (r := IR.std140) (r' := IR.std430) rfl Is cur lc la

/-! ### Arrays and matrices -/

theorem array_rel140 {c : Bool} {F I : SizeAlign} (h : Rel c F I) {n : Nat} (hn : 1 ≤ n) :
    Rel true (FrontEnd.std140.array F n).1 (IR.arrayOf IR.std140 I n) := by
  have hn0 : (n == 0) = false := by
    simp; omega
  have hM : max F.align 16 = alignUp I.align 16 := by
    rw [alignUp_16_of_pow2 h.pow2, h.align, Nat.max_comm]
  have hMpow : Pow2 (max F.align 16) := Pow2.max (h.align ▸ h.pow2) pow2_16
  have hMpos := hMpow.pos
  have hle : I.align ≤ max F.align 16 := h.align ▸ Nat.le_max_left ..
  -- the stride both sides use
  have hS := h.alignUp_eq hMpow hle
  have hF : (FrontEnd.std140.array F n).1 =
      ⟨alignUp (alignUp F.size (max F.align 16) * (n - 1) + F.size) (max F.align 16),
        max F.align 16⟩ := by
    show (FrontEnd.glslArray ⟨F.size, max F.align 16⟩ n).1 = _
    simp [FrontEnd.glslArray, FrontEnd.defaultArray, hn0]
  have hI : IR.arrayOf IR.std140 I n =
      ⟨alignUp (alignUp I.size (alignUp I.align 16)) (alignUp I.align 16) * (n - 1) +
          alignUp I.size (alignUp I.align 16), alignUp I.align 16⟩ := by
    simp [IR.arrayOf, hn0, IR.std140, SizeAlign.stride]
  rw [hF, hI, ← hM]
  have hd : max F.align 16 ∣ alignUp I.size (max F.align 16) * (n - 1) :=
    Nat.dvd_trans (alignUp_dvd _ _) (Nat.dvd_mul_right _ _)
  have hSS : alignUp (alignUp I.size (max F.align 16)) (max F.align 16) =
      alignUp I.size (max F.align 16) :=
    alignUp_of_dvd hMpos (alignUp_dvd _ _)
  refine ⟨rfl, ?_, hMpow, ?_⟩
  · simp only [ite_true]
    rw [hS, hSS, alignUp_add_of_dvd hMpos hd, hS,
      alignUp_of_dvd hMpos (Nat.dvd_add hd (alignUp_dvd _ _))]
  · have := Nat.lt_of_lt_of_le h.pos (le_alignUp I.size hMpos)
    show 0 < _ * (n - 1) + _
    rw [hSS]
    omega

/-! ### Structs -/

theorem struct_rel140 {Fs : List SizeAlign} {Is : List (SizeAlign × Bool)} (h : RelList Fs Is)
    (hne : Is ≠ []) :
    Rel true (FrontEnd.structOf FrontEnd.std140 Fs).total (IR.structOf IR.std140 Is).total ∧
    (FrontEnd.structOf FrontEnd.std140 Fs).offsets = (IR.structOf IR.std140 Is).offsets := by
  have hfacts := relList_pow2 Fs Is h
  have hloop := loop_agree Is Fs ⟨0, 16⟩ 0 false 0 h (by decide) rfl
  have hApow := fieldsAlign_pow2 Is fun f hf => (hfacts f hf).1
  have hBpow : Pow2 (max 16 (IR.fieldsAlign Is)) := Pow2.max pow2_16 hApow
  have hB := hBpow.pos
  have hAB : IR.fieldsAlign Is ∣ max 16 (IR.fieldsAlign Is) :=
    Pow2.dvd_of_le hApow hBpow (Nat.le_max_right ..)
  have hround := nextStart_round (max 16 (IR.fieldsAlign Is)) hB Is 0 false 0 (by simp)
    (fun f hf => ⟨(hfacts f hf).1.pos,
      Nat.dvd_trans (Pow2.dvd_of_le (hfacts f hf).1 hApow (le_fieldsAlign Is f hf)) hAB⟩)
  have hF : FrontEnd.structOf FrontEnd.std140 Fs =
      { offsets := (FrontEnd.addFields FrontEnd.std430 ⟨0, 16⟩ Fs).1
        total := ⟨alignUp (FrontEnd.addFields FrontEnd.std430 ⟨0, 16⟩ Fs).2.size
                    (FrontEnd.addFields FrontEnd.std430 ⟨0, 16⟩ Fs).2.align,
                  (FrontEnd.addFields FrontEnd.std430 ⟨0, 16⟩ Fs).2.align⟩ } := by
    rw [← addFields_std140]; rfl
  have hI : IR.structOf IR.std140 Is =
      { offsets := IR.fieldOffsets IR.std430 0 false 0 Is
        total := ⟨alignUp (IR.fieldsEnd IR.std430 0 false 0 Is) (alignUp (IR.fieldsAlign Is) 16),
                  alignUp (IR.fieldsAlign Is) 16⟩ } := by
    rw [← fieldOffsets_std140, ← fieldsEnd_std140]; rfl
  rw [hF, hI, alignUp_16_of_pow2 hApow]
  refine ⟨⟨?_, ?_, hBpow, ?_⟩, hloop.1⟩
  · exact hloop.2.2
  · show alignUp _ _ = if true then alignUp _ _ else _
    simp only [ite_true]
    rw [hloop.2.1, hloop.2.2, hround, alignUp_alignUp_of_dvd hB hB (Nat.dvd_refl _)]
  · show 0 < alignUp _ _
    cases Is with
    | nil => exact absurd rfl hne
    | cons f fs =>
      have hpos := IR.fieldsEnd_pos IR.std430_forward f fs (hfacts f (List.mem_cons_self ..)).2
        (fun g hg => (hfacts g hg).1.pos)
      exact Nat.lt_of_lt_of_le hpos (le_alignUp _ hB)

/-! ### Every well-formed type -/

mutual
/-- For every well-formed type, the front-end and IR std140 rules agree on the
alignment, and the front-end size is the IR size, rounded up to the alignment
when the type is an array, matrix or struct. -/
theorem std140_agree (colMajor : Bool) :
    ∀ t : Ty, t.WF →
      Rel t.isComposite (FrontEnd.layout FrontEnd.std140 colMajor t)
        (IR.layout IR.std140 colMajor t)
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
      · exact array_rel140 (vector_rel s h.2.1 h.2.2) h.1.1
      · exact array_rel140 (vector_rel s h.1.1 h.1.2) h.2.1
  | .array e n, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout, Ty.isComposite]
      exact array_rel140 (std140_agree colMajor e h.2) h.1
  | .struct fs, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout, Ty.isComposite]
      have hne : IR.layoutFields IR.std140 colMajor fs ≠ [] := by
        cases fs with
        | nil => exact absurd rfl h.1
        | cons f fs => simp [IR.layoutFields]
      exact (struct_rel140 (std140_fields_agree colMajor fs h.2) hne).1

theorem std140_fields_agree (colMajor : Bool) :
    ∀ fs : List Ty, Ty.WFList fs →
      RelList (FrontEnd.layoutFields FrontEnd.std140 colMajor fs)
        (IR.layoutFields IR.std140 colMajor fs)
  | [], _ => by simp [FrontEnd.layoutFields, IR.layoutFields, RelList]
  | f :: fs, h => by
      simp only [Ty.WFList] at h
      simp only [FrontEnd.layoutFields, IR.layoutFields, RelList]
      exact ⟨std140_agree colMajor f h.1, std140_fields_agree colMajor fs h.2⟩
end

/-- The reflection API and the SPIR-V emitter report the same offset for every
field of every well-formed struct under std140. -/
theorem std140_offsets_agree (colMajor : Bool) (fields : List Ty)
    (h : (Ty.struct fields).WF) :
    (FrontEnd.structLayout FrontEnd.std140 colMajor fields).offsets =
      (IR.structLayout IR.std140 colMajor fields).offsets := by
  simp only [Ty.WF] at h
  have hne : IR.layoutFields IR.std140 colMajor fields ≠ [] := by
    cases fields with
    | nil => exact absurd rfl h.1
    | cons f fs => simp [IR.layoutFields]
  exact (struct_rel140 (std140_fields_agree colMajor fields h.2) hne).2

/-- The reflection API and the SPIR-V emitter report the same stride for every
array of a well-formed element type under std140. -/
theorem std140_stride_agree (colMajor : Bool) (elem : Ty) (h : elem.WF) :
    FrontEnd.arrayStride FrontEnd.std140 (FrontEnd.layout FrontEnd.std140 colMajor elem) =
      IR.arrayStride IR.std140 (IR.layout IR.std140 colMajor elem) := by
  have hrel := std140_agree colMajor elem h
  have hM : max (FrontEnd.layout FrontEnd.std140 colMajor elem).align 16 =
      alignUp (IR.layout IR.std140 colMajor elem).align 16 := by
    rw [alignUp_16_of_pow2 hrel.pow2, hrel.align, Nat.max_comm]
  have hMpow := hM ▸ Pow2.max (hrel.align ▸ hrel.pow2) pow2_16
  show (FrontEnd.glslArray _ 1).2 = SizeAlign.stride _
  simp only [FrontEnd.glslArray, FrontEnd.defaultArray, SizeAlign.stride]
  show alignUp _ (max _ 16) = alignUp (alignUp _ (alignUp _ 16)) (alignUp _ 16)
  rw [hM, alignUp_alignUp_of_dvd hMpow.pos hMpow.pos (Nat.dvd_refl _)]
  apply hrel.alignUp_eq hMpow
  rw [alignUp_16_of_pow2 hrel.pow2]
  exact Nat.le_max_right ..

end Slang.Layout

/-
The front-end HLSL constant-buffer rules and the IR D3D constant-buffer rules
agree.

Unlike std430 and std140, the two implementations compute the same size and
alignment for every well-formed type (`d3dcb_layout_eq`): neither rounds the
size of an array or struct, and both align arrays, matrices and structs to 16.
They differ in one place only, the order of the two steps that place a field.
The front end (`HLSLConstantBufferLayoutRulesImpl::AddStructField`) first
aligns the offset to the field's alignment and then moves it to the next
16-byte register if the field would straddle one; the IR rules
(`ConstantBufferLayoutRules`) first check for straddling at the unaligned
offset and then align. `cb_place` shows the two orders give the same offset
whenever the field's alignment divides 16 and either equals 16 or divides the
field's size, which holds for every well-formed type (`CBOk`).
-/
import Slang.Layout.Std140

namespace Slang.Layout

/-- What the proof needs of every field layout under the constant-buffer rules:
the alignment divides 16, the size is non-zero, and a field aligned to less than
16 has a size that is a multiple of its alignment. -/
structure CBOk (I : SizeAlign) : Prop where
  dvd16 : I.align ∣ 16
  pos : 0 < I.size
  fit : I.align = 16 ∨ I.align ∣ I.size

theorem dvd16_cases : ∀ a, a < 17 → a ∣ 16 → a = 1 ∨ a = 2 ∨ a = 4 ∨ a = 8 ∨ a = 16 := by
  decide

theorem CBOk.align_pos {I : SizeAlign} (h : CBOk I) : 0 < I.align :=
  Nat.pos_of_dvd_of_pos h.dvd16 (by decide)

theorem CBOk.max16 {I : SizeAlign} (h : CBOk I) : max I.align 16 = 16 :=
  Nat.max_eq_right (Nat.le_of_dvd (by decide) h.dvd16)

/-- Aligning a field and then moving it past a 16-byte boundary it would
straddle (the front end) gives the same offset as moving it first and aligning
afterwards (the IR rules), when the alignment `a` divides 16 and either equals
16 or divides the size `z`.

Consider a `float2` (`z = 8`, `a = 4`) placed after 9 bytes. The IR rules see
bytes 9..16 straddle the boundary at 16 and move to 16; the front end aligns to
12, sees bytes 12..19 straddle it, and also moves to 16. -/
theorem cb_place (cur z a : Nat) (ha : a ∣ 16) (hd : a = 16 ∨ a ∣ z) :
    (if alignUp cur a / 16 != (alignUp cur a + z - 1) / 16
      then alignUp (alignUp cur a) 16 else alignUp cur a) =
      alignUp (if cur / 16 != (cur + z - 1) / 16 then alignUp cur 16 else cur) a := by
  have hle : a ≤ 16 := Nat.le_of_dvd (by decide) ha
  rcases dvd16_cases a (by omega) ha with rfl | rfl | rfl | rfl | rfl <;>
  · simp only [alignUp, bne_iff_ne, ne_eq] at hd ⊢
    split <;> split <;> omega

/-- The constant-buffer struct loops agree: the front end's running struct is
always where the IR rules stand, aligned to 16. -/
theorem cb_loop :
    ∀ (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      (∀ f ∈ Is, CBOk f.1) →
      FrontEnd.addFields FrontEnd.hlslConstantBuffer ⟨cur, 16⟩ (Is.map Prod.fst) =
        (IR.fieldOffsets IR.d3dConstantBuffer cur lc la Is,
          ⟨IR.fieldsEnd IR.d3dConstantBuffer cur lc la Is, 16⟩)
  | [], _, _, _, _ => rfl
  | (I, c) :: Is, cur, lc, la, h => by
      have hI : CBOk I := h (I, c) (List.mem_cons_self ..)
      have hI0 : (I.size == 0) = false := by
        have := hI.pos
        simp; omega
      have hadd : FrontEnd.hlslConstantBuffer.addField ⟨cur, 16⟩ I =
          (IR.place IR.d3dConstantBuffer cur lc la I,
            ⟨IR.place IR.d3dConstantBuffer cur lc la I + I.size, 16⟩) := by
        simp only [FrontEnd.hlslConstantBuffer, IR.place, IR.d3dConstantBuffer]
        rw [cb_place cur I.size I.align hI.dvd16 hI.fit, Nat.max_comm, hI.max16]
      have ih := cb_loop Is (IR.place IR.d3dConstantBuffer cur lc la I + I.size) c I.align
        (fun g hg => h g (List.mem_cons_of_mem _ hg))
      simp only [List.map, FrontEnd.addFields, hI0, hadd, ih]
      rfl

theorem cb_total (Is : List (SizeAlign × Bool)) :
    (IR.structOf IR.d3dConstantBuffer Is).total =
      ⟨IR.fieldsEnd IR.d3dConstantBuffer 0 false 0 Is, 16⟩ := rfl

theorem cb_fieldsEnd_pos (I : SizeAlign × Bool) (Is : List (SizeAlign × Bool))
    (h : ∀ f ∈ I :: Is, CBOk f.1) :
    0 < IR.fieldsEnd IR.d3dConstantBuffer 0 false 0 (I :: Is) :=
  IR.fieldsEnd_pos IR.d3dConstantBuffer_forward I Is (h I (List.mem_cons_self ..)).pos
    (fun g hg => (h g hg).align_pos)

theorem cb_struct {Is : List (SizeAlign × Bool)} (h : ∀ f ∈ Is, CBOk f.1) :
    FrontEnd.structOf FrontEnd.hlslConstantBuffer (Is.map Prod.fst) =
      IR.structOf IR.d3dConstantBuffer Is := by
  have hloop := cb_loop Is 0 false 0 h
  show (let (offs, s) := FrontEnd.addFields FrontEnd.hlslConstantBuffer ⟨0, 16⟩ (Is.map Prod.fst)
        ({ offsets := offs, total := s } : StructLayout)) = _
  rw [hloop]
  rfl

/-- The layout of an array under both rule sets, once its element is known to
satisfy `CBOk`. -/
theorem cb_array {E : SizeAlign} (hE : CBOk E) {n : Nat} (hn : 1 ≤ n) :
    (FrontEnd.hlslConstantBuffer.array E n).1 = IR.arrayOf IR.d3dConstantBuffer E n ∧
    CBOk (IR.arrayOf IR.d3dConstantBuffer E n) := by
  have hn0 : (n == 0) = false := by
    simp; omega
  have hI : IR.arrayOf IR.d3dConstantBuffer E n =
      ⟨alignUp E.size 16 * (n - 1) + E.size, 16⟩ := by
    simp [IR.arrayOf, hn0, IR.d3dConstantBuffer, SizeAlign.stride]
  refine ⟨?_, ?_⟩
  · show (FrontEnd.defaultArray ⟨E.size, max E.align 16⟩ n).1 = _
    rw [hI, hE.max16]
    simp [FrontEnd.defaultArray, hn0]
  · rw [hI]
    refine ⟨Nat.dvd_refl _, ?_, Or.inl rfl⟩
    have := hE.pos
    show 0 < _ * (n - 1) + _
    omega

theorem cb_scalar (s : Scalar) : CBOk (scalarLayout 4 s) := by
  refine ⟨?_, ?_, Or.inr (Nat.dvd_refl _)⟩ <;> cases s <;> decide

theorem cb_vector (s : Scalar) {n : Nat} (h1 : 1 ≤ n) :
    CBOk (IR.d3dConstantBuffer.vector (scalarLayout 4 s) n) := by
  refine ⟨(cb_scalar s).dvd16, ?_, Or.inr (Nat.dvd_mul_right _ _)⟩
  exact Nat.mul_pos (cb_scalar s).pos h1

mutual
/-- For every well-formed type, the front-end HLSL constant-buffer rules and the
IR D3D constant-buffer rules compute the same size and alignment. -/
theorem d3dcb_agree (colMajor : Bool) :
    ∀ t : Ty, t.WF →
      FrontEnd.layout FrontEnd.hlslConstantBuffer colMajor t =
        IR.layout IR.d3dConstantBuffer colMajor t ∧
      CBOk (IR.layout IR.d3dConstantBuffer colMajor t)
  | .scalar s, _ => ⟨rfl, cb_scalar s⟩
  | .vector s n, h => by
      simp only [Ty.WF] at h
      exact ⟨rfl, cb_vector s h.1⟩
  | .matrix s rows cols, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout]
      cases colMajor
      · exact cb_array (cb_vector s h.2.1) h.1.1
      · exact cb_array (cb_vector s h.1.1) h.2.1
  | .array e n, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout]
      have ih := d3dcb_agree colMajor e h.2
      rw [ih.1]
      exact cb_array ih.2 h.1
  | .struct fs, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout]
      have ih := d3dcb_fields_agree colMajor fs h.2
      rw [ih.1, cb_struct ih.2, cb_total]
      refine ⟨rfl, Nat.dvd_refl _, ?_, Or.inl rfl⟩
      cases fs with
      | nil => exact absurd rfl h.1
      | cons f fs =>
        have h2 := ih.2
        simp only [IR.layoutFields] at h2 ⊢
        exact cb_fieldsEnd_pos _ _ h2

theorem d3dcb_fields_agree (colMajor : Bool) :
    ∀ fs : List Ty, Ty.WFList fs →
      FrontEnd.layoutFields FrontEnd.hlslConstantBuffer colMajor fs =
        (IR.layoutFields IR.d3dConstantBuffer colMajor fs).map Prod.fst ∧
      ∀ f ∈ IR.layoutFields IR.d3dConstantBuffer colMajor fs, CBOk f.1
  | [], _ => by simp [FrontEnd.layoutFields, IR.layoutFields]
  | f :: fs, h => by
      simp only [Ty.WFList] at h
      have hf := d3dcb_agree colMajor f h.1
      have ih := d3dcb_fields_agree colMajor fs h.2
      simp only [FrontEnd.layoutFields, IR.layoutFields, List.map]
      refine ⟨by rw [hf.1, ih.1], ?_⟩
      intro g hg
      rcases List.mem_cons.mp hg with rfl | hg
      · exact hf.2
      · exact ih.2 g hg
end

/-- For every well-formed type, the reflection API and the IR report the same
size and alignment under the D3D constant-buffer rules. -/
theorem d3dcb_layout_eq (colMajor : Bool) (t : Ty) (h : t.WF) :
    FrontEnd.layout FrontEnd.hlslConstantBuffer colMajor t =
      IR.layout IR.d3dConstantBuffer colMajor t :=
  (d3dcb_agree colMajor t h).1

/-- The reflection API and the IR report the same field offsets, struct size and
struct alignment for every well-formed struct under the D3D constant-buffer
rules. -/
theorem d3dcb_struct_agree (colMajor : Bool) (fields : List Ty)
    (h : (Ty.struct fields).WF) :
    FrontEnd.structLayout FrontEnd.hlslConstantBuffer colMajor fields =
      IR.structLayout IR.d3dConstantBuffer colMajor fields := by
  simp only [Ty.WF] at h
  have hf := d3dcb_fields_agree colMajor fields h.2
  simp only [FrontEnd.structLayout, IR.structLayout]
  rw [hf.1, cb_struct hf.2]

/-- The reflection API and the IR report the same offset for every field of every
well-formed struct under the D3D constant-buffer rules. -/
theorem d3dcb_offsets_agree (colMajor : Bool) (fields : List Ty)
    (h : (Ty.struct fields).WF) :
    (FrontEnd.structLayout FrontEnd.hlslConstantBuffer colMajor fields).offsets =
      (IR.structLayout IR.d3dConstantBuffer colMajor fields).offsets := by
  rw [d3dcb_struct_agree colMajor fields h]

/-- The reflection API and the IR report the same stride for every array of a
well-formed element type under the D3D constant-buffer rules. -/
theorem d3dcb_stride_agree (colMajor : Bool) (elem : Ty) (h : elem.WF) :
    FrontEnd.arrayStride FrontEnd.hlslConstantBuffer
        (FrontEnd.layout FrontEnd.hlslConstantBuffer colMajor elem) =
      IR.arrayStride IR.d3dConstantBuffer (IR.layout IR.d3dConstantBuffer colMajor elem) := by
  have ⟨heq, hok⟩ := d3dcb_agree colMajor elem h
  rw [heq]
  show alignUp _ (max _ 16) = alignUp _ 16
  rw [hok.max16]
  rfl

end Slang.Layout

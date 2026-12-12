/-
The front-end CPU rules and the IR C rules agree.

Both rule sets make every array, matrix and struct size a multiple of its
alignment: the front end rounds the struct size in `EndStructLayout`
(`CPULayoutRulesImpl`), the IR rules round in `alignCompositeElement`
(`CLayoutRules`). Since every field then ends on a multiple of its own
alignment, the IR's `adjustOffset` (round the offset up to the last field's
alignment) never moves anything, and the two struct loops coincide.

`c_cpu_agree` proves that the two compute the same size and alignment for every
well-formed type; `c_cpu_struct_agree` concludes that the field offsets, struct
size and struct alignment are the same, and `c_cpu_stride_agree` that array
strides are the same.
-/
import Slang.Layout.Std140

namespace Slang.Layout

/-- What the proof needs of every layout under the C rules: the alignment is
non-zero, the size is non-zero, and the size is a multiple of the alignment. -/
structure COk (I : SizeAlign) : Prop where
  align_pos : 0 < I.align
  pos : 0 < I.size
  dvd : I.align ∣ I.size

/-- Rounding to a number that already divides `x` changes nothing, including
rounding zero to zero (the IR loop's starting state). -/
theorem alignUp_self_of_dvd {x a : Nat} (h : a ∣ x) : alignUp x a = x := by
  rcases Nat.eq_zero_or_pos a with rfl | ha
  · have : x = 0 := Nat.eq_zero_of_zero_dvd h
    subst this; rfl
  · exact alignUp_of_dvd ha h

theorem one_le_fieldsAlign : ∀ Is : List (SizeAlign × Bool), 1 ≤ IR.fieldsAlign Is
  | [] => Nat.le_refl 1
  | _ :: fs => Nat.le_trans (one_le_fieldsAlign fs) (Nat.le_max_right ..)

/-- The C and CPU struct loops agree: the front end's running struct size is
where the IR rules stand, and its running alignment is the largest field
alignment so far. -/
theorem c_loop :
    ∀ (Is : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la amax : Nat),
      (∀ f ∈ Is, COk f.1) → 1 ≤ amax → la ∣ cur →
      FrontEnd.addFields FrontEnd.cpu ⟨cur, amax⟩ (Is.map Prod.fst) =
        (IR.fieldOffsets IR.c cur lc la Is,
          ⟨IR.fieldsEnd IR.c cur lc la Is, max amax (IR.fieldsAlign Is)⟩)
  | [], cur, _, _, amax, _, hm, _ => by
      simp only [List.map, FrontEnd.addFields, IR.fieldOffsets, IR.fieldsEnd, IR.fieldsAlign]
      rw [Nat.max_eq_left hm]
  | (I, c) :: Is, cur, lc, la, amax, h, hm, hd => by
      have hI : COk I := h (I, c) (List.mem_cons_self ..)
      have hI0 : (I.size == 0) = false := by
        have := hI.pos
        simp; omega
      have hplace : IR.place IR.c cur lc la I = alignUp cur I.align := by
        show alignUp (alignUp cur la) I.align = _
        rw [alignUp_self_of_dvd hd]
      have hadd : FrontEnd.cpu.addField ⟨cur, amax⟩ I =
          (IR.place IR.c cur lc la I,
            ⟨IR.place IR.c cur lc la I + I.size, max amax I.align⟩) := by
        rw [hplace]; rfl
      have ih := c_loop Is (IR.place IR.c cur lc la I + I.size) c I.align (max amax I.align)
        (fun g hg => h g (List.mem_cons_of_mem _ hg))
        (Nat.le_trans hm (Nat.le_max_left ..))
        (by rw [hplace]; exact Nat.dvd_add (alignUp_dvd _ _) hI.dvd)
      simp only [List.map, FrontEnd.addFields, hI0, hadd, ih, IR.fieldOffsets, IR.fieldsEnd,
        IR.fieldsAlign, Nat.max_assoc]
      rfl

theorem c_struct {Is : List (SizeAlign × Bool)} (h : ∀ f ∈ Is, COk f.1) :
    FrontEnd.structOf FrontEnd.cpu (Is.map Prod.fst) = IR.structOf IR.c Is := by
  have hloop := c_loop Is 0 false 0 1 h (Nat.le_refl 1) (Nat.dvd_refl 0)
  show (let (offs, s) := FrontEnd.addFields FrontEnd.cpu ⟨0, 1⟩ (Is.map Prod.fst)
        ({ offsets := offs, total := ⟨alignUp s.size s.align, s.align⟩ } : StructLayout)) = _
  rw [hloop, Nat.max_eq_right (one_le_fieldsAlign Is)]
  rfl

theorem c_total (Is : List (SizeAlign × Bool)) :
    (IR.structOf IR.c Is).total =
      ⟨alignUp (IR.fieldsEnd IR.c 0 false 0 Is) (IR.fieldsAlign Is), IR.fieldsAlign Is⟩ := rfl

/-- The layout of an array under both rule sets, once its element is known to
satisfy `COk`. -/
theorem c_array {E : SizeAlign} (hE : COk E) {n : Nat} (hn : 1 ≤ n) :
    (FrontEnd.cpu.array E n).1 = IR.arrayOf IR.c E n ∧ COk (IR.arrayOf IR.c E n) := by
  have hn0 : (n == 0) = false := by
    simp; omega
  have hround : alignUp E.size E.align = E.size := alignUp_of_dvd hE.align_pos hE.dvd
  have hI : IR.arrayOf IR.c E n = ⟨E.size * (n - 1) + E.size, E.align⟩ := by
    simp [IR.arrayOf, hn0, IR.c, SizeAlign.stride, hround]
  refine ⟨?_, ?_⟩
  · show (FrontEnd.defaultArray E n).1 = _
    rw [hI]
    simp [FrontEnd.defaultArray, hn0, hround]
  · rw [hI]
    refine ⟨hE.align_pos, ?_, Nat.dvd_add (Nat.dvd_trans hE.dvd (Nat.dvd_mul_right _ _)) hE.dvd⟩
    have := hE.pos
    show 0 < _ * (n - 1) + _
    omega

theorem c_scalar (s : Scalar) : COk (scalarLayout 1 s) := by
  refine ⟨?_, ?_, Nat.dvd_refl _⟩ <;> cases s <;> decide

theorem c_vector (s : Scalar) {n : Nat} (h1 : 1 ≤ n) :
    COk (IR.c.vector (scalarLayout 1 s) n) :=
  ⟨(c_scalar s).align_pos, Nat.mul_pos (c_scalar s).pos h1, Nat.dvd_mul_right _ _⟩

mutual
/-- For every well-formed type, the front-end CPU rules and the IR C rules
compute the same size and alignment. -/
theorem c_cpu_agree (colMajor : Bool) :
    ∀ t : Ty, t.WF →
      FrontEnd.layout FrontEnd.cpu colMajor t = IR.layout IR.c colMajor t ∧
      COk (IR.layout IR.c colMajor t)
  | .scalar s, _ => ⟨rfl, c_scalar s⟩
  | .vector s n, h => by
      simp only [Ty.WF] at h
      exact ⟨rfl, c_vector s h.1⟩
  | .matrix s rows cols, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout]
      cases colMajor
      · exact c_array (c_vector s h.2.1) h.1.1
      · exact c_array (c_vector s h.1.1) h.2.1
  | .array e n, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout]
      have ih := c_cpu_agree colMajor e h.2
      rw [ih.1]
      exact c_array ih.2 h.1
  | .struct fs, h => by
      simp only [Ty.WF] at h
      simp only [FrontEnd.layout, IR.layout]
      have ih := c_cpu_fields_agree colMajor fs h.2
      rw [ih.1, c_struct ih.2, c_total]
      have hA := one_le_fieldsAlign (IR.layoutFields IR.c colMajor fs)
      refine ⟨rfl, hA, ?_, alignUp_dvd _ _⟩
      cases fs with
      | nil => exact absurd rfl h.1
      | cons f fs =>
        have h2 := ih.2
        simp only [IR.layoutFields] at h2 hA ⊢
        have hpos := IR.fieldsEnd_pos IR.c_forward _ _ (h2 _ (List.mem_cons_self ..)).pos
          (fun g hg => (h2 g hg).align_pos)
        exact Nat.lt_of_lt_of_le hpos (le_alignUp _ hA)

theorem c_cpu_fields_agree (colMajor : Bool) :
    ∀ fs : List Ty, Ty.WFList fs →
      FrontEnd.layoutFields FrontEnd.cpu colMajor fs =
        (IR.layoutFields IR.c colMajor fs).map Prod.fst ∧
      ∀ f ∈ IR.layoutFields IR.c colMajor fs, COk f.1
  | [], _ => by simp [FrontEnd.layoutFields, IR.layoutFields]
  | f :: fs, h => by
      simp only [Ty.WFList] at h
      have hf := c_cpu_agree colMajor f h.1
      have ih := c_cpu_fields_agree colMajor fs h.2
      simp only [FrontEnd.layoutFields, IR.layoutFields, List.map]
      refine ⟨by rw [hf.1, ih.1], ?_⟩
      intro g hg
      rcases List.mem_cons.mp hg with rfl | hg
      · exact hf.2
      · exact ih.2 g hg
end

/-- For every well-formed type, the reflection API and the IR report the same
size and alignment under the CPU / C rules. -/
theorem c_cpu_layout_eq (colMajor : Bool) (t : Ty) (h : t.WF) :
    FrontEnd.layout FrontEnd.cpu colMajor t = IR.layout IR.c colMajor t :=
  (c_cpu_agree colMajor t h).1

/-- The reflection API and the IR report the same field offsets, struct size and
struct alignment for every well-formed struct under the CPU / C rules. -/
theorem c_cpu_struct_agree (colMajor : Bool) (fields : List Ty)
    (h : (Ty.struct fields).WF) :
    FrontEnd.structLayout FrontEnd.cpu colMajor fields =
      IR.structLayout IR.c colMajor fields := by
  simp only [Ty.WF] at h
  have hf := c_cpu_fields_agree colMajor fields h.2
  simp only [FrontEnd.structLayout, IR.structLayout]
  rw [hf.1, c_struct hf.2]

/-- The reflection API and the IR report the same offset for every field of every
well-formed struct under the CPU / C rules. -/
theorem c_cpu_offsets_agree (colMajor : Bool) (fields : List Ty)
    (h : (Ty.struct fields).WF) :
    (FrontEnd.structLayout FrontEnd.cpu colMajor fields).offsets =
      (IR.structLayout IR.c colMajor fields).offsets := by
  rw [c_cpu_struct_agree colMajor fields h]

/-- The reflection API and the IR report the same stride for every array of a
well-formed element type under the CPU / C rules. -/
theorem c_cpu_stride_agree (colMajor : Bool) (elem : Ty) (h : elem.WF) :
    FrontEnd.arrayStride FrontEnd.cpu (FrontEnd.layout FrontEnd.cpu colMajor elem) =
      IR.arrayStride IR.c (IR.layout IR.c colMajor elem) := by
  have ⟨heq, hok⟩ := c_cpu_agree colMajor elem h
  rw [heq]
  show alignUp _ _ = alignUp (alignUp _ _) _
  rw [alignUp_of_dvd hok.align_pos hok.dvd]
  exact (alignUp_of_dvd hok.align_pos hok.dvd).symm

end Slang.Layout

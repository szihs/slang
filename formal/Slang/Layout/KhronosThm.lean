/-
The OpenGL 4.6 text of std430 (`Slang.Layout.Khronos`, reading "a matrix
follows rule 4") is the compiler's IR std430 rule set, for every well-formed
type: same base alignment, the text's extent is the IR size, and the members
of every structure sit at the same offsets (`std430_text_eq_ir`,
`std430_text_offsets`). Through `std430_offsets_agree` the reflection model
(front-end std430) gives the same offsets too.

The text of std140 (either reading) agrees with the front-end std140 rule set
up to the size of arrays, matrices and structures, which the front end and
the IR round up to the alignment and the text leaves at the last consumed
unit (`std140_text_rel`); every member offset equals the front-end and IR
std140 offsets (`std140_text_offsets`).

The other reading of the std430 exception, in which matrix columns keep the
vec4 rounding, disagrees with the compiler (`std430_matrix_reading_differs`).
-/
import Slang.Layout.Khronos
import Slang.Layout.Std140

namespace Slang.Layout.Khronos

open Slang.Layout

/-- The text's description of a type agrees with an IR layout: same base
alignment, the extent is the IR size, and rules 4 to 10 round the next member
exactly when the IR's `adjustOffset` does (after an array, matrix or struct). -/
structure Agrees (m : Member) (l : SizeAlign) (c : Bool) : Prop where
  align : m.align = l.align
  extent : m.extent = l.size
  rounds : m.roundsNext = c

/-- A scalar or vector: rules 1 to 3 give the IR std430 vector rule. The IR
stride of the element (size rounded to alignment) is the alignment. -/
structure VecFacts (m : Member) (l : SizeAlign) : Prop where
  agrees : Agrees m l false
  stride : alignUp l.size l.align = l.align
  pos : 0 < l.align

theorem scalar_facts (s : Scalar) : VecFacts (vector s 1) (scalarLayout 4 s) := by
  cases s <;> exact ⟨⟨rfl, rfl, rfl⟩, by decide, by decide⟩

theorem vector_facts (s : Scalar) {n : Nat} (h1 : 1 ≤ n) (h4 : n ≤ 4) :
    VecFacts (vector s n) (IR.std430.vector (scalarLayout 4 s) n) := by
  have : n = 1 ∨ n = 2 ∨ n = 3 ∨ n = 4 := by omega
  rcases this with rfl | rfl | rfl | rfl <;> cases s <;> exact ⟨⟨rfl, rfl, rfl⟩, by decide, by decide⟩

theorem ir430_arrayOf (l : SizeAlign) {n : Nat} (hn : 1 ≤ n) :
    IR.arrayOf IR.std430 l n = ⟨alignUp l.size l.align * (n - 1) + l.size, l.align⟩ := by
  have hn0 : (n == 0) = false := by simp; omega
  simp [IR.arrayOf, hn0, IR.std430, SizeAlign.stride]

/-- Rule 4 under std430 (no vec4 rounding) is the IR array of a vector. -/
theorem arrayOfVectors_agrees {m : Member} {l : SizeAlign} (h : VecFacts m l) {n : Nat} (hn : 1 ≤ n) :
    Agrees (arrayOfVectors .std430 m n) (IR.arrayOf IR.std430 l n) true := by
  rw [ir430_arrayOf l hn]
  refine ⟨h.agrees.align, ?_, rfl⟩
  show m.align * (n - 1) + m.extent = alignUp l.size l.align * (n - 1) + l.size
  rw [h.stride, h.agrees.align, h.agrees.extent]

/-- Rules 6 and 8 (an array of `n` matrices is `n * count` vectors) give the
IR's array of matrices, which is an array of arrays of vectors. -/
theorem arrayOfMatrices_agrees {m : Member} {l : SizeAlign} (h : VecFacts m l) {count n : Nat}
    (hc : 1 ≤ count) (hn : 1 ≤ n) :
    Agrees (arrayOfVectors .std430 m (n * count))
      (IR.arrayOf IR.std430 (IR.arrayOf IR.std430 l count) n) true := by
  rw [ir430_arrayOf l hc, ir430_arrayOf _ hn]
  refine ⟨h.agrees.align, ?_, rfl⟩
  show m.align * (n * count - 1) + m.extent =
    alignUp (alignUp l.size l.align * (count - 1) + l.size) l.align * (n - 1) +
      (alignUp l.size l.align * (count - 1) + l.size)
  rw [h.stride, h.agrees.align, h.agrees.extent]
  have hd : l.align ∣ l.align * (count - 1) := Nat.dvd_mul_right _ _
  rw [alignUp_add_of_dvd h.pos hd, h.stride]
  obtain ⟨n', rfl⟩ : ∃ n', n = n' + 1 := ⟨n - 1, by omega⟩
  obtain ⟨c', rfl⟩ : ∃ c', count = c' + 1 := ⟨count - 1, by omega⟩
  simp only [Nat.add_sub_cancel]
  generalize l.align = A
  generalize l.size = E
  have e1 : (n' + 1) * (c' + 1) - 1 = n' * c' + n' + c' := by
    rw [Nat.add_mul, Nat.mul_add, Nat.one_mul, Nat.mul_one]; omega
  rw [e1, Nat.add_mul, Nat.mul_add, Nat.mul_add, Nat.mul_comm (A*c') n', Nat.mul_left_comm,
    Nat.mul_comm A n']
  omega

/-- Rule 10 (and arrays of arrays) is the IR array of a composite. -/
theorem arrayOfComposites_agrees {m : Member} {l : SizeAlign} {c : Bool} (h : Agrees m l c)
    {n : Nat} (hn : 1 ≤ n) :
    Agrees (arrayOfComposites m n) (IR.arrayOf IR.std430 l n) true := by
  rw [ir430_arrayOf l hn]
  refine ⟨h.align, ?_, rfl⟩
  show alignUp m.extent m.align * (n - 1) + m.extent = alignUp l.size l.align * (n - 1) + l.size
  rw [h.align, h.extent]

/-- Member lists that agree pairwise. -/
def AgreesList : List Member → List (SizeAlign × Bool) → Prop
  | [], [] => True
  | m :: ms, (l, c) :: ls => Agrees m l c ∧ AgreesList ms ls
  | _, _ => False

/-- The text's member placement is the IR's struct loop under std430. -/
theorem members_agree :
    ∀ (ms : List Member) (ls : List (SizeAlign × Bool)), AgreesList ms ls →
      ∀ (base : Nat) (pr : Bool) (pa : Nat),
        memberOffsets base pr pa ms = IR.fieldOffsets IR.std430 base pr pa ls ∧
        membersEnd base pr pa ms = IR.fieldsEnd IR.std430 base pr pa ls
  | [], [], _, _, _, _ => ⟨rfl, rfl⟩
  | [], _ :: _, h, _, _, _ => by simp [AgreesList] at h
  | _ :: _, [], h, _, _, _ => by simp [AgreesList] at h
  | m :: ms, (l, c) :: ls, h, base, pr, pa => by
      obtain ⟨hm, hrest⟩ := h
      have hoff : alignUp (if pr then alignUp base pa else base) m.align =
          IR.place IR.std430 base pr pa l := by
        rw [IR.place, adjust_eq, hm.align]
      have ih := members_agree ms ls hrest (IR.place IR.std430 base pr pa l + l.size) c l.align
      simp only [memberOffsets, membersEnd, IR.fieldOffsets, IR.fieldsEnd]
      rw [hoff, hm.extent, hm.rounds, hm.align, ih.1, ih.2]
      exact ⟨rfl, rfl⟩

theorem largestAlign_eq :
    ∀ (ms : List Member) (ls : List (SizeAlign × Bool)), AgreesList ms ls → ms ≠ [] →
      (∀ p ∈ ls, 0 < p.1.align) → largestAlign ms = IR.fieldsAlign ls
  | [], _, _, h, _ => absurd rfl h
  | [m], [(l, c)], h, _, hp => by
      have hpos : 0 < l.align := hp (l, c) (List.mem_cons_self ..)
      show max m.align 0 = max l.align 1
      rw [h.1.align]
      omega
  | m :: m2 :: ms, (l, c) :: ls, h, _, hp => by
      obtain ⟨hm, hrest⟩ := h
      cases ls with
      | nil => simp [AgreesList] at hrest
      | cons p ls =>
        have ih := largestAlign_eq (m2 :: ms) (p :: ls) hrest (by simp)
          (fun q hq => hp q (List.mem_cons_of_mem _ hq))
        simp only [largestAlign] at ih ⊢
        simp only [IR.fieldsAlign]
        rw [hm.align, ih]
        rfl
  | [_], [], h, _, _ => by simp [AgreesList] at h
  | [_], _ :: _ :: _, h, _, _ => by simp [AgreesList] at h
  | _ :: _ :: _, [], h, _, _ => by simp [AgreesList] at h

theorem agreesList_pos :
    ∀ (ls : List (SizeAlign × Bool)) (fs : List Ty) (cm : Bool), ls = IR.layoutFields IR.std430 cm fs →
      Ty.WFList fs → ∀ p ∈ ls, 0 < p.1.align
  | _, [], _, h, _ => by subst h; simp [IR.layoutFields]
  | _, f :: fs, cm, h, hw => by
      subst h
      intro p hp
      simp only [IR.layoutFields, List.mem_cons] at hp
      simp only [Ty.WFList] at hw
      rcases hp with rfl | hp
      · have := std430_agree cm f hw.1
        exact this.pow2.pos
      · exact agreesList_pos _ fs cm rfl hw.2 p hp

mutual
/-- The OpenGL 4.6 std430 text agrees with the IR std430 rule set on every
well-formed type, in both matrix orders. -/
theorem std430_text_eq_ir (cm : Bool) :
    ∀ t : Ty, t.WF →
      Agrees (layout .std430 .matrixFollowsRule4 cm t) (IR.layout IR.std430 cm t) t.isComposite
  | .scalar s, _ => (scalar_facts s).agrees
  | .vector s n, h => (vector_facts s h.1 h.2).agrees
  | .matrix s r c, h => by
      simp only [Ty.WF] at h
      simp only [layout, IR.layout, Ty.isComposite]
      cases cm
      · exact arrayOfVectors_agrees (vector_facts s h.2.1 h.2.2) h.1.1
      · exact arrayOfVectors_agrees (vector_facts s h.1.1 h.1.2) h.2.1
  | .array e n, h => by
      simp only [Ty.WF] at h
      cases e with
      | scalar s =>
          simp only [layout, IR.layout, Ty.isComposite]
          exact arrayOfVectors_agrees (scalar_facts s) h.1
      | vector s k =>
          simp only [Ty.WF] at h
          simp only [layout, IR.layout, Ty.isComposite]
          exact arrayOfVectors_agrees (vector_facts s h.2.1 h.2.2) h.1
      | matrix s r c =>
          simp only [Ty.WF] at h
          simp only [layout, IR.layout, Ty.isComposite]
          cases cm
          · exact arrayOfMatrices_agrees (vector_facts s h.2.2.1 h.2.2.2) h.2.1.1 h.1
          · exact arrayOfMatrices_agrees (vector_facts s h.2.1.1 h.2.1.2) h.2.2.1 h.1
      | array e2 m =>
          have ih := std430_text_eq_ir cm (.array e2 m) h.2
          simp only [layout, IR.layout, Ty.isComposite] at ih ⊢
          exact arrayOfComposites_agrees ih h.1
      | struct fs =>
          have ih := std430_text_eq_ir cm (.struct fs) h.2
          simp only [layout, IR.layout, Ty.isComposite] at ih ⊢
          exact arrayOfComposites_agrees ih h.1
  | .struct fs, h => by
      simp only [Ty.WF] at h
      have hl := std430_text_fields cm fs h.2
      have hm := members_agree _ _ hl 0 false 0
      have hne : layoutFields .std430 .matrixFollowsRule4 cm fs ≠ [] := by
        cases fs with
        | nil => exact absurd rfl h.1
        | cons f fs => simp [layoutFields]
      have ha := largestAlign_eq _ _ hl hne (agreesList_pos _ fs cm rfl h.2)
      refine ⟨?_, ?_, rfl⟩
      · show vec4Round .std430 (largestAlign _) = (IR.std430.alignComposite _).align
        simp only [vec4Round, ha]
        rfl
      · show membersEnd 0 false 0 _ = (IR.std430.alignComposite _).size
        rw [hm.2]
        rfl
theorem std430_text_fields (cm : Bool) :
    ∀ fs : List Ty, Ty.WFList fs →
      AgreesList (layoutFields .std430 .matrixFollowsRule4 cm fs) (IR.layoutFields IR.std430 cm fs)
  | [], _ => by simp [layoutFields, IR.layoutFields, AgreesList]
  | f :: fs, h => by
      simp only [Ty.WFList] at h
      simp only [layoutFields, IR.layoutFields, AgreesList]
      exact ⟨std430_text_eq_ir cm f h.1, std430_text_fields cm fs h.2⟩
end

/-- Every member offset the std430 text gives equals the offset the SPIR-V
emitter (IR std430) and reflection (front-end std430) use. -/
theorem std430_text_offsets (cm : Bool) (fs : List Ty) (h : (Ty.struct fs).WF) :
    structOffsets .std430 .matrixFollowsRule4 cm fs = (IR.structLayout IR.std430 cm fs).offsets ∧
    structOffsets .std430 .matrixFollowsRule4 cm fs = (FrontEnd.structLayout FrontEnd.std430 cm fs).offsets := by
  have hl := std430_text_fields cm fs h.2
  have hm := members_agree _ _ hl 0 false 0
  refine ⟨hm.1, ?_⟩
  rw [std430_offsets_agree cm fs h]
  exact hm.1

/-- The other reading of the std430 exception (matrix columns keep the vec4
rounding) puts the `float` after a `float2x2` at 32, where the compiler (and
the rule-4 reading) put it at 16. -/
theorem std430_matrix_reading_differs (cm : Bool) :
    structOffsets .std430 .matrixKeepsVec4 cm [.matrix .float 2 2, .scalar .float] = [0, 32] ∧
    structOffsets .std430 .matrixFollowsRule4 cm [.matrix .float 2 2, .scalar .float] = [0, 16] ∧
    (IR.structLayout IR.std430 cm [.matrix .float 2 2, .scalar .float]).offsets = [0, 16] := by
  cases cm <;> decide

/-! ### std140

The text's std140 extent of an array, matrix or structure is the last unit
consumed; the IR and the front end report that rounded up to the alignment.
Since rule 4 to 10 round the next member's base offset to the same alignment,
the offsets agree. We relate the text to the front-end std140 layout with the
std430 relation `Rel` (front-end size = text extent rounded up, for
composites), which lets us reuse `struct_rel140` for structures. -/

/-- A text member as an IR field: its extent as size, and whether it rounds
the next member. -/
def toIR (m : Member) : SizeAlign × Bool := (⟨m.extent, m.align⟩, m.roundsNext)

theorem alignUp_small {x a : Nat} (hx : 0 < x) (ha : 0 < a) (h : x ≤ a) : alignUp x a = a := by
  apply Nat.le_antisymm
  · exact alignUp_le_of_dvd ha (Nat.dvd_refl a) h
  · obtain ⟨k, hk⟩ := alignUp_dvd x a
    have h1 := Nat.lt_of_lt_of_le hx (le_alignUp x ha)
    rw [hk] at h1 ⊢
    have : 0 < k := Nat.pos_of_mul_pos_left h1
    calc a = a * 1 := (Nat.mul_one a).symm
      _ ≤ a * k := Nat.mul_le_mul_left a this

/-- What the std140 text and an IR std140 layout `J` of a composite share:
the alignment (a multiple of 16), and the size once rounded up. -/
structure Ok140 (m : Member) (J : SizeAlign) : Prop where
  align : m.align = J.align
  round : alignUp m.extent m.align = alignUp J.size J.align
  pos : 0 < m.extent
  rounds : m.roundsNext = true
  dvd16 : 16 ∣ m.align

theorem transfer {F J : SizeAlign} {m : Member} (h : Rel true F J) (o : Ok140 m J) :
    Rel true F (toIR m).1 :=
  ⟨h.align.trans o.align.symm, by rw [h.size]; exact o.round.symm, by show Pow2 m.align; rw [o.align]; exact h.pow2, o.pos⟩

theorem vec_small (s : Scalar) {n : Nat} (h1 : 1 ≤ n) (h4 : n ≤ 4) :
    0 < (vector s n).extent ∧ (vector s n).extent ≤ (vector s n).align ∧ 0 < (vector s n).align := by
  have : n = 1 ∨ n = 2 ∨ n = 3 ∨ n = 4 := by omega
  rcases this with rfl | rfl | rfl | rfl <;> cases s <;> decide

theorem ir140_vecArray {l : SizeAlign} (hp : 0 < l.size) (hle : l.size ≤ l.align) {n : Nat} (hn : 1 ≤ n) :
    IR.arrayOf IR.std140 l n = ⟨alignUp l.align 16 * n, alignUp l.align 16⟩ := by
  have hn0 : (n == 0) = false := by simp; omega
  have ha : 0 < alignUp l.align 16 := Nat.lt_of_lt_of_le (by omega) (le_alignUp l.align (by decide))
  have hs : alignUp l.size (alignUp l.align 16) = alignUp l.align 16 :=
    alignUp_small hp ha (Nat.le_trans hle (le_alignUp _ (by decide)))
  simp only [IR.arrayOf, hn0, Bool.false_eq_true, ite_false, IR.std140, SizeAlign.stride]
  rw [hs, alignUp_of_dvd ha (Nat.dvd_refl _)]
  obtain ⟨n', rfl⟩ : ∃ n', n = n' + 1 := ⟨n - 1, by omega⟩
  simp only [Nat.add_sub_cancel, Nat.mul_add, Nat.mul_one]

/-- Rule 4 (std140) and rules 5 and 7 against the IR array of vectors. -/
theorem vecArray_ok {m : Member} (hp : 0 < m.extent) (hle : m.extent ≤ m.align) {n : Nat} (hn : 1 ≤ n) :
    Ok140 (arrayOfVectors .std140 m n) (IR.arrayOf IR.std140 (toIR m).1 n) := by
  rw [ir140_vecArray (l := (toIR m).1) hp hle hn]
  have ha : 0 < alignUp m.align 16 := Nat.lt_of_lt_of_le (by omega) (le_alignUp m.align (by decide))
  have hs : alignUp m.extent (alignUp m.align 16) = alignUp m.align 16 :=
    alignUp_small hp ha (Nat.le_trans hle (le_alignUp _ (by decide)))
  refine ⟨rfl, ?_, ?_, rfl, alignUp_dvd _ _⟩
  · show alignUp (alignUp m.align 16 * (n - 1) + m.extent) (alignUp m.align 16) =
      alignUp (alignUp m.align 16 * n) (alignUp m.align 16)
    rw [alignUp_add_of_dvd ha (Nat.dvd_mul_right _ _), hs,
      alignUp_of_dvd ha (Nat.dvd_mul_right _ _)]
    obtain ⟨n', rfl⟩ : ∃ n', n = n' + 1 := ⟨n - 1, by omega⟩
    simp only [Nat.add_sub_cancel, Nat.mul_add, Nat.mul_one]
  · show 0 < alignUp m.align 16 * (n - 1) + m.extent
    omega

/-- Rules 6 and 8 (std140) against the IR array of arrays of vectors. -/
theorem matArray_ok {m : Member} (hp : 0 < m.extent) (hle : m.extent ≤ m.align) {c n : Nat} (hc : 1 ≤ c) (hn : 1 ≤ n) :
    Ok140 (arrayOfVectors .std140 m (n * c))
      (IR.arrayOf IR.std140 (IR.arrayOf IR.std140 (toIR m).1 c) n) := by
  have hnc : 1 ≤ n * c := Nat.mul_le_mul hn hc
  have h1 := vecArray_ok hp hle hnc
  rw [ir140_vecArray (l := (toIR m).1) hp hle hnc] at h1
  rw [ir140_vecArray (l := (toIR m).1) hp hle hc]
  change Ok140 _ ⟨alignUp m.align 16 * (n * c), alignUp m.align 16⟩ at h1
  change Ok140 _ (IR.arrayOf IR.std140 ⟨alignUp m.align 16 * c, alignUp m.align 16⟩ n)
  generalize hA : alignUp m.align 16 = A at h1
  have hA16 : 16 ∣ A := hA ▸ alignUp_dvd _ _
  have hApos : 0 < A := by rw [← hA]; exact Nat.lt_of_lt_of_le (by omega) (le_alignUp m.align (by decide))
  have hAA : alignUp A 16 = A := alignUp_of_dvd (by decide) hA16
  have hn0 : (n == 0) = false := by simp; omega
  have hJ : IR.arrayOf IR.std140 ⟨A * c, A⟩ n = ⟨A * c * n, A⟩ := by
    simp only [IR.arrayOf, hn0, Bool.false_eq_true, ite_false, IR.std140, SizeAlign.stride]
    show (⟨alignUp (alignUp (A * c) (alignUp A 16)) (alignUp A 16) * (n - 1) +
        alignUp (A * c) (alignUp A 16), alignUp A 16⟩ : SizeAlign) = _
    rw [hAA, alignUp_of_dvd hApos (Nat.dvd_mul_right _ _), alignUp_of_dvd hApos (Nat.dvd_mul_right _ _)]
    obtain ⟨n', rfl⟩ : ∃ n', n = n' + 1 := ⟨n - 1, by omega⟩
    simp only [Nat.add_sub_cancel, Nat.mul_add, Nat.mul_one]
  rw [hJ]
  refine ⟨h1.align, ?_, h1.pos, rfl, h1.dvd16⟩
  rw [h1.round, Nat.mul_assoc, Nat.mul_comm c n]

/-- Rule 10 and arrays of arrays (std140) against the IR array of a composite. -/
theorem compArray_ok {m : Member} (hp : 0 < m.extent) (hapos : 0 < m.align) (hd : 16 ∣ m.align)
    {n : Nat} (hn : 1 ≤ n) :
    Ok140 (arrayOfComposites m n) (IR.arrayOf IR.std140 (toIR m).1 n) := by
  have hn0 : (n == 0) = false := by simp; omega
  have hAA : alignUp m.align 16 = m.align := alignUp_of_dvd (by decide) hd
  have hJ : IR.arrayOf IR.std140 (toIR m).1 n =
      ⟨alignUp m.extent m.align * (n - 1) + alignUp m.extent m.align, m.align⟩ := by
    simp only [IR.arrayOf, hn0, Bool.false_eq_true, ite_false, IR.std140, SizeAlign.stride]
    show (⟨alignUp (alignUp m.extent (alignUp m.align 16)) (alignUp m.align 16) * (n - 1) +
        alignUp m.extent (alignUp m.align 16), alignUp m.align 16⟩ : SizeAlign) = _
    rw [hAA, alignUp_of_dvd hapos (alignUp_dvd _ _)]
  rw [hJ]
  have hdm : m.align ∣ alignUp m.extent m.align * (n - 1) :=
    Nat.dvd_trans (alignUp_dvd _ _) (Nat.dvd_mul_right _ _)
  refine ⟨rfl, ?_, ?_, rfl, hd⟩
  · show alignUp (alignUp m.extent m.align * (n - 1) + m.extent) m.align = _
    rw [alignUp_add_of_dvd hapos hdm]
    exact (alignUp_of_dvd hapos (Nat.dvd_add hdm (alignUp_dvd _ _))).symm
  · show 0 < alignUp m.extent m.align * (n - 1) + m.extent
    omega

theorem finish {F J : SizeAlign} {m : Member} (hr : Rel true F J) (o : Ok140 m J) :
    Rel true F (toIR m).1 ∧ m.roundsNext = true ∧ (true = true → 16 ∣ m.align) :=
  ⟨transfer hr o, o.rounds, fun _ => o.dvd16⟩

theorem scalarIR (s : Scalar) : (toIR (vector s 1)).1 = scalarLayout 4 s := by
  cases s <;> rfl

theorem vecIR (s : Scalar) {n : Nat} (h1 : 1 ≤ n) (h4 : n ≤ 4) :
    (toIR (vector s n)).1 = IR.std140.vector (scalarLayout 4 s) n := by
  obtain ⟨⟨ha, he, _⟩, _, _⟩ := vector_facts s h1 h4
  show (⟨(vector s n).extent, (vector s n).align⟩ : SizeAlign) = IR.std430.vector (scalarLayout 4 s) n
  rw [he, ha]

/-- Under std140 both readings of the std430 exception coincide. -/
theorem matrixVectors140 (rd : Reading) (s : Scalar) (k n : Nat) :
    matrixVectors .std140 rd s k n = arrayOfVectors .std140 (vector s k) n := by
  cases rd <;> rfl

theorem vecArray_ok' (s : Scalar) {k : Nat} (h1 : 1 ≤ k) (h4 : k ≤ 4) {n : Nat} (hn : 1 ≤ n) :
    Ok140 (arrayOfVectors .std140 (vector s k) n)
      (IR.arrayOf IR.std140 (IR.std140.vector (scalarLayout 4 s) k) n) := by
  have hv := vec_small s h1 h4
  have o := vecArray_ok hv.1 hv.2.1 hn
  rwa [vecIR s h1 h4] at o

theorem matArray_ok' (s : Scalar) {k : Nat} (h1 : 1 ≤ k) (h4 : k ≤ 4) {c n : Nat} (hc : 1 ≤ c)
    (hn : 1 ≤ n) :
    Ok140 (arrayOfVectors .std140 (vector s k) (n * c))
      (IR.arrayOf IR.std140 (IR.arrayOf IR.std140 (IR.std140.vector (scalarLayout 4 s) k) c) n) := by
  have hv := vec_small s h1 h4
  have o := matArray_ok hv.1 hv.2.1 hc hn
  rwa [vecIR s h1 h4] at o

theorem one_le_fieldsAlign : ∀ l : List (SizeAlign × Bool), 1 ≤ IR.fieldsAlign l
  | [] => Nat.le_refl 1
  | (_, _) :: fs => Nat.le_trans (one_le_fieldsAlign fs) (Nat.le_max_right ..)

theorem agreesList_toIR : ∀ ms : List Member, AgreesList ms (ms.map toIR)
  | [] => trivial
  | _ :: ms => ⟨⟨rfl, rfl, rfl⟩, agreesList_toIR ms⟩

mutual
/-- The OpenGL 4.6 std140 text and the front-end std140 rule set: same base
alignment, and the front-end size is the text's extent, rounded up to the
alignment for arrays, matrices and structures, which are exactly the members
after which rules 4 to 10 round the next base offset. Both readings of the
std430 exception give the same std140 layout. -/
theorem std140_text_rel (rd : Reading) (cm : Bool) :
    ∀ t : Ty, t.WF →
      Rel t.isComposite (FrontEnd.layout FrontEnd.std140 cm t) (toIR (layout .std140 rd cm t)).1 ∧
      (layout .std140 rd cm t).roundsNext = t.isComposite ∧
      (t.isComposite = true → 16 ∣ (layout .std140 rd cm t).align)
  | .scalar s, h => by
      have hr := std140_agree cm (.scalar s) h
      refine ⟨?_, rfl, fun h => by simp [Ty.isComposite] at h⟩
      show Rel false _ (toIR (vector s 1)).1
      rw [scalarIR]; exact hr
  | .vector s n, h => by
      have hr := std140_agree cm (.vector s n) h
      refine ⟨?_, rfl, fun h => by simp [Ty.isComposite] at h⟩
      show Rel false _ (toIR (vector s n)).1
      rw [vecIR s h.1 h.2]; exact hr
  | .matrix s r c, h => by
      have hr := std140_agree cm (.matrix s r c) h
      simp only [Ty.WF] at h
      cases cm <;> cases rd
      · exact finish hr (vecArray_ok' s h.2.1 h.2.2 h.1.1)
      · exact finish hr (vecArray_ok' s h.2.1 h.2.2 h.1.1)
      · exact finish hr (vecArray_ok' s h.1.1 h.1.2 h.2.1)
      · exact finish hr (vecArray_ok' s h.1.1 h.1.2 h.2.1)
  | .array e n, h => by
      have hr := std140_agree cm (.array e n) h
      simp only [Ty.WF] at h
      cases e with
      | scalar s =>
          have hv := vec_small s (n := 1) (by decide) (by decide)
          have o := vecArray_ok hv.1 hv.2.1 h.1
          rw [scalarIR] at o
          exact finish hr o
      | vector s k =>
          simp only [Ty.WF] at h
          exact finish hr (vecArray_ok' s h.2.1 h.2.2 h.1)
      | matrix s r c =>
          simp only [Ty.WF] at h
          cases cm <;> cases rd
          · exact finish hr (matArray_ok' s h.2.2.1 h.2.2.2 h.2.1.1 h.1)
          · exact finish hr (matArray_ok' s h.2.2.1 h.2.2.2 h.2.1.1 h.1)
          · exact finish hr (matArray_ok' s h.2.1.1 h.2.1.2 h.2.2.1 h.1)
          · exact finish hr (matArray_ok' s h.2.1.1 h.2.1.2 h.2.2.1 h.1)
      | array e2 k =>
          have ih := std140_text_rel rd cm (.array e2 k) h.2
          have ha := array_rel140 ih.1 h.1
          exact finish ha (compArray_ok ih.1.pos ih.1.pow2.pos (ih.2.2 rfl) h.1)
      | struct fs =>
          have ih := std140_text_rel rd cm (.struct fs) h.2
          have ha := array_rel140 ih.1 h.1
          exact finish ha (compArray_ok ih.1.pos ih.1.pow2.pos (ih.2.2 rfl) h.1)
  | .struct fs, h => by
      simp only [Ty.WF] at h
      have hl := std140_text_fields rd cm fs h.2
      generalize hms : layoutFields .std140 rd cm fs = ms at hl
      have hne : ms.map toIR ≠ [] := by
        cases fs with
        | nil => exact absurd rfl h.1
        | cons f fs => rw [← hms]; simp [layoutFields]
      have hne' : ms ≠ [] := by intro e; rw [e] at hne; exact hne rfl
      have hs := struct_rel140 hl hne
      have hfacts := relList_pow2 _ _ hl
      have hm := members_agree ms (ms.map toIR) (agreesList_toIR ms) 0 false 0
      have hla := largestAlign_eq ms (ms.map toIR) (agreesList_toIR ms) hne'
        (fun p hp => (hfacts p hp).1.pos)
      have hA : 0 < alignUp (IR.fieldsAlign (ms.map toIR)) 16 := by
        have : 1 ≤ IR.fieldsAlign (ms.map toIR) := one_le_fieldsAlign _
        exact Nat.lt_of_lt_of_le this (le_alignUp _ (by decide))
      have hend : membersEnd 0 false 0 ms = IR.fieldsEnd IR.std140 0 false 0 (ms.map toIR) := by
        rw [hm.2, fieldsEnd_std140]
      have o : Ok140 (structOf .std140 ms) (IR.structOf IR.std140 (ms.map toIR)).total := by
        refine ⟨?_, ?_, ?_, rfl, alignUp_dvd _ _⟩
        · show alignUp (largestAlign ms) 16 = alignUp (IR.fieldsAlign (ms.map toIR)) 16
          rw [hla]
        · show alignUp (membersEnd 0 false 0 ms) (alignUp (largestAlign ms) 16) =
            alignUp (alignUp (IR.fieldsEnd IR.std140 0 false 0 (ms.map toIR))
              (alignUp (IR.fieldsAlign (ms.map toIR)) 16)) (alignUp (IR.fieldsAlign (ms.map toIR)) 16)
          rw [hla, hend, alignUp_of_dvd hA (alignUp_dvd _ _)]
        · show 0 < membersEnd 0 false 0 ms
          rw [hm.2]
          cases hc : ms.map toIR with
          | nil => exact absurd hc hne
          | cons p ps =>
            rw [hc] at hfacts
            exact IR.fieldsEnd_pos IR.std430_forward p ps (hfacts p (List.mem_cons_self ..)).2
              (fun g hg => (hfacts g hg).1.pos)
      subst hms
      exact finish hs.1 o
theorem std140_text_fields (rd : Reading) (cm : Bool) :
    ∀ fs : List Ty, Ty.WFList fs →
      RelList (FrontEnd.layoutFields FrontEnd.std140 cm fs)
        ((layoutFields .std140 rd cm fs).map toIR)
  | [], _ => by simp [FrontEnd.layoutFields, layoutFields, RelList]
  | f :: fs, h => by
      simp only [Ty.WFList] at h
      have h1 := std140_text_rel rd cm f h.1
      refine ⟨?_, std140_text_fields rd cm fs h.2⟩
      show Rel (layout .std140 rd cm f).roundsNext _ _
      rw [h1.2.1]
      exact h1.1
end

/-- Every member offset the std140 text gives (under either reading) equals
the offset reflection (front-end std140) and the SPIR-V emitter (IR std140)
use. -/
theorem std140_text_offsets (rd : Reading) (cm : Bool) (fs : List Ty) (h : (Ty.struct fs).WF) :
    structOffsets .std140 rd cm fs = (FrontEnd.structLayout FrontEnd.std140 cm fs).offsets ∧
    structOffsets .std140 rd cm fs = (IR.structLayout IR.std140 cm fs).offsets := by
  have h' := h
  simp only [Ty.WF] at h'
  have hl := std140_text_fields rd cm fs h'.2
  have hne : (layoutFields .std140 rd cm fs).map toIR ≠ [] := by
    cases fs with
    | nil => exact absurd rfl h'.1
    | cons f fs => simp [layoutFields]
  have hs := struct_rel140 hl hne
  have hm := members_agree _ _ (agreesList_toIR (layoutFields .std140 rd cm fs)) 0 false 0
  have e1 : structOffsets .std140 rd cm fs = (FrontEnd.structLayout FrontEnd.std140 cm fs).offsets := by
    show memberOffsets 0 false 0 _ = (FrontEnd.structOf FrontEnd.std140 _).offsets
    rw [hm.1, hs.2, ← fieldOffsets_std140]
    rfl
  exact ⟨e1, e1.trans (std140_offsets_agree cm fs h)⟩

end Slang.Layout.Khronos

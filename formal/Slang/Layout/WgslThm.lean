/-
Theorems about the WGSL layout model (`Slang.Layout.Wgsl`).

1. The W3C rules are sound: in every structure, every member starts on a
   multiple of its member alignment, no two members overlap, every member ends
   within the structure, and the structure's size is a multiple of its
   alignment (§ 14.4.2 "Structure Member Layout", § 14.4.1 "Alignment and Size").
2. The emitter's `@align` scheme reproduces the compiler's offsets: when a
   struct's fields were placed by the compiler's struct loop (each field at the
   next multiple of its alignment) and the struct alignment `A` is a common
   multiple of the field alignments, writing `@align(gcd(offset, A))` on every
   member makes the W3C rules put every member at the compiler's offset, and
   gives the struct alignment `A` and size `roundUp(A, end)`
   (`gcd_attrs_reproduce`, `gcd_struct_layout`).
3. Counterexamples, checked by evaluation: an array of `half` in a uniform
   buffer is written as `array<vec8<f16>, N>`, which has no WGSL layout; and
   under `-fvk-use-dx-layout` the emitted uniform struct is laid out by WGSL at
   offsets that differ both from the D3D rule the IR used and from reflection.
-/
import Slang.Layout.Wgsl
import Slang.Layout.Std140

namespace Slang.Layout.Wgsl

/-! ## 1. Soundness of the W3C structure layout -/

theorem memberOffsets_length : ∀ (e : Nat) (ms : List SizeAlign),
    (memberOffsets e ms).length = ms.length
  | _, [] => rfl
  | e, m :: ms => by
      simp only [memberOffsets, List.length_cons]
      rw [memberOffsets_length]

/-- Every member offset is a multiple of the member's alignment
(`OffsetOfMember(S, i) = roundUp(AlignOfMember(S, i), …)`). -/
theorem memberOffsets_aligned : ∀ (e : Nat) (ms : List SizeAlign),
    ∀ p ∈ (memberOffsets e ms).zip ms, p.2.align ∣ p.1
  | _, [], p, hp => by simp [memberOffsets] at hp
  | e, m :: ms, p, hp => by
      simp only [memberOffsets, List.zip_cons_cons, List.mem_cons] at hp
      rcases hp with rfl | hp
      · exact alignUp_dvd _ _
      · exact memberOffsets_aligned _ ms p hp

/-- With positive alignments, members never start before the point the
layout starts from. -/
theorem memberOffsets_ge : ∀ (e : Nat) (ms : List SizeAlign), (∀ m ∈ ms, 0 < m.align) →
    ∀ o ∈ memberOffsets e ms, e ≤ o
  | _, [], _, o, ho => by simp [memberOffsets] at ho
  | e, m :: ms, h, o, ho => by
      have hm := h m (List.mem_cons_self ..)
      simp only [memberOffsets, List.mem_cons] at ho
      rcases ho with rfl | ho
      · exact le_alignUp e hm
      · have := memberOffsets_ge _ ms (fun x hx => h x (List.mem_cons_of_mem _ hx)) o ho
        have := le_alignUp e hm
        omega

/-- No two members overlap: for members `i < j`,
`OffsetOfMember(S, i) + SizeOfMember(S, i) ≤ OffsetOfMember(S, j)`. -/
theorem members_disjoint : ∀ (e : Nat) (ms : List SizeAlign), (∀ m ∈ ms, 0 < m.align) →
    List.Pairwise (fun p q => p.1 + p.2.size ≤ q.1) ((memberOffsets e ms).zip ms)
  | _, [], _ => by simp [memberOffsets]
  | e, m :: ms, h => by
      simp only [memberOffsets, List.zip_cons_cons, List.pairwise_cons]
      have hrest : ∀ x ∈ ms, 0 < x.align := fun x hx => h x (List.mem_cons_of_mem _ hx)
      refine ⟨?_, members_disjoint _ ms hrest⟩
      intro q hq
      exact memberOffsets_ge _ ms hrest q.1 (List.of_mem_zip hq).1

theorem le_justPast : ∀ (e : Nat) (ms : List SizeAlign), (∀ m ∈ ms, 0 < m.align) →
    e ≤ justPast e ms
  | _, [], _ => Nat.le_refl _
  | e, x :: xs, h => by
      have hx := h x (List.mem_cons_self ..)
      simp only [justPast]
      have := le_justPast (alignUp e x.align + x.size) xs (fun y hy => h y (List.mem_cons_of_mem _ hy))
      have := le_alignUp e hx
      omega

/-- Every member ends at or before `justPastLastMember`. -/
theorem member_end_le_justPast : ∀ (e : Nat) (ms : List SizeAlign), (∀ m ∈ ms, 0 < m.align) →
    ∀ p ∈ (memberOffsets e ms).zip ms, p.1 + p.2.size ≤ justPast e ms
  | _, [], _, p, hp => by simp [memberOffsets] at hp
  | e, m :: ms, h, p, hp => by
      have hrest : ∀ x ∈ ms, 0 < x.align := fun x hx => h x (List.mem_cons_of_mem _ hx)
      have hge : ∀ e', e' ≤ justPast e' ms := fun e' => le_justPast e' ms hrest
      simp only [memberOffsets, List.zip_cons_cons, List.mem_cons] at hp
      simp only [justPast]
      rcases hp with rfl | hp
      · exact hge _
      · exact member_end_le_justPast _ ms hrest p hp

theorem le_maxAlign : ∀ (ms : List SizeAlign), ∀ m ∈ ms, m.align ≤ maxAlign ms
  | [], _, h => by simp at h
  | x :: xs, m, h => by
      simp only [maxAlign]
      rcases List.mem_cons.mp h with rfl | h
      · exact Nat.le_max_left ..
      · exact Nat.le_trans (le_maxAlign xs m h) (Nat.le_max_right ..)

/-- The structure row of § 14.4.1 is sound: the structure has positive
alignment, its size is a multiple of its alignment, and every member lies
inside it. -/
theorem structSA_sound (ms : List SizeAlign) (l : SizeAlign) (hl : structSA ms = some l)
    (h : ∀ m ∈ ms, 0 < m.align) :
    0 < l.align ∧ l.align ∣ l.size ∧
      ∀ p ∈ (memberOffsets 0 ms).zip ms, p.1 + p.2.size ≤ l.size := by
  unfold structSA at hl
  cases ms with
  | nil => simp at hl
  | cons m ms =>
      simp only [List.isEmpty_cons, Bool.false_eq_true, ite_false, Option.some.injEq] at hl
      subst hl
      have hpos : 0 < maxAlign (m :: ms) :=
        Nat.lt_of_lt_of_le (h m (List.mem_cons_self ..)) (le_maxAlign _ m (List.mem_cons_self ..))
      refine ⟨hpos, alignUp_dvd _ _, ?_⟩
      intro p hp
      exact Nat.le_trans (member_end_le_justPast 0 _ h p hp) (le_alignUp _ hpos)

/-- `StrideOf` is at least the element size and a multiple of its alignment. -/
theorem strideOf_sound (e : SizeAlign) (h : 0 < e.align) :
    e.size ≤ strideOf e ∧ e.align ∣ strideOf e :=
  ⟨le_alignUp _ h, alignUp_dvd _ _⟩

/-- The soundness statement for a structure type as written: if the W3C table
gives the structure a layout and every member alignment is positive, every
member is aligned, members are pairwise disjoint and lie inside the structure. -/
theorem struct_layout_sound (name : String) (members : List (WTy × Option Nat × Option Nat))
    (sas : List SizeAlign) (l : SizeAlign)
    (hm : memberLayouts members = some sas) (hl : layout (.struct name members) = some l)
    (hpos : ∀ m ∈ sas, 0 < m.align) :
    (∀ p ∈ (memberOffsets 0 sas).zip sas, p.2.align ∣ p.1) ∧
    List.Pairwise (fun p q => p.1 + p.2.size ≤ q.1) ((memberOffsets 0 sas).zip sas) ∧
    (∀ p ∈ (memberOffsets 0 sas).zip sas, p.1 + p.2.size ≤ l.size) ∧
    l.align ∣ l.size := by
  have hs : structSA sas = some l := by
    simp only [layout, hm, Option.bind_some] at hl
    exact hl
  have := structSA_sound sas l hs hpos
  exact ⟨memberOffsets_aligned 0 sas, members_disjoint 0 sas hpos, this.2.2, this.2.1⟩

/-! ## 2. The emitter's `@align(gcd(offset, A))` reproduces the compiler's offsets -/

/-- Rounding up to a coarser alignment `g` changes nothing when `g` divides the
finer rounding's result. -/
theorem alignUp_coarser {e a g : Nat} (ha : 0 < a) (hg : 0 < g) (hag : a ∣ g)
    (hgo : g ∣ alignUp e a) : alignUp e g = alignUp e a := by
  apply Nat.le_antisymm
  · exact alignUp_le_of_dvd hg hgo (le_alignUp e ha)
  · exact alignUp_le_of_dvd ha (Nat.dvd_trans hag (alignUp_dvd e g)) (le_alignUp e hg)

/-- Replace each member alignment by `gcd(offset, A)`, the offset being the
one the compiler computed: what `emitStructFieldAttributes` writes. -/
def gcdAligned (A : Nat) : List SizeAlign → List Nat → List SizeAlign
  | m :: ms, o :: os => ⟨m.size, Nat.gcd o A⟩ :: gcdAligned A ms os
  | _, _ => []

/-- The members the compiler placed with its struct loop, re-laid out by the
W3C rules with the emitted `@align` values, land at the same offsets and end at
the same place. -/
theorem gcd_attrs_reproduce (A : Nat) (hA : 0 < A) :
    ∀ (e : Nat) (ms : List SizeAlign), (∀ m ∈ ms, 0 < m.align ∧ m.align ∣ A) →
      memberOffsets e (gcdAligned A ms (memberOffsets e ms)) = memberOffsets e ms ∧
      justPast e (gcdAligned A ms (memberOffsets e ms)) = justPast e ms
  | _, [], _ => ⟨rfl, rfl⟩
  | e, m :: ms, h => by
      obtain ⟨hm, hmA⟩ := h m (List.mem_cons_self ..)
      have hrest := fun x hx => h x (List.mem_cons_of_mem _ hx)
      have hg : 0 < Nat.gcd (alignUp e m.align) A := Nat.gcd_pos_of_pos_right _ hA
      have hsame : alignUp e (Nat.gcd (alignUp e m.align) A) = alignUp e m.align :=
        alignUp_coarser hm hg (Nat.dvd_gcd (alignUp_dvd _ _) hmA) (Nat.gcd_dvd_left _ _)
      have ih := gcd_attrs_reproduce A hA (alignUp e m.align + m.size) ms hrest
      simp only [memberOffsets, gcdAligned, justPast]
      rw [hsame]
      exact ⟨by rw [ih.1], ih.2⟩

theorem maxAlign_gcdAligned_le (A : Nat) (hA : 0 < A) :
    ∀ (ms : List SizeAlign) (os : List Nat), maxAlign (gcdAligned A ms os) ≤ A
  | m :: ms, o :: os => by
      simp only [gcdAligned, maxAlign]
      exact Nat.max_le.mpr ⟨Nat.le_of_dvd hA (Nat.gcd_dvd_right _ _),
        maxAlign_gcdAligned_le A hA ms os⟩
  | [], _ => Nat.zero_le _
  | _ :: _, [] => Nat.zero_le _

/-- The struct as the W3C rules see it: alignment `A` (the first member is at
offset 0 and gets `@align(gcd(0, A)) = @align(A)`), size `roundUp(A, end)`. -/
theorem gcd_struct_layout (A : Nat) (hA : 0 < A) (ms : List SizeAlign) (hne : ms ≠ [])
    (h : ∀ m ∈ ms, 0 < m.align ∧ m.align ∣ A) :
    structSA (gcdAligned A ms (memberOffsets 0 ms)) = some ⟨alignUp (justPast 0 ms) A, A⟩ ∧
    memberOffsets 0 (gcdAligned A ms (memberOffsets 0 ms)) = memberOffsets 0 ms := by
  obtain ⟨hoffs, hjp⟩ := gcd_attrs_reproduce A hA 0 ms h
  cases ms with
  | nil => exact absurd rfl hne
  | cons m ms =>
      have hm := (h m (List.mem_cons_self ..)).1
      have h0 : alignUp 0 m.align = 0 := alignUp_of_dvd hm (Nat.dvd_zero _)
      have hmax : maxAlign (gcdAligned A (m :: ms) (memberOffsets 0 (m :: ms))) = A := by
        simp only [memberOffsets, gcdAligned, maxAlign, h0, Nat.gcd_zero_left]
        exact Nat.max_eq_left (maxAlign_gcdAligned_le A hA _ _)
      refine ⟨?_, hoffs⟩
      have hne' : (gcdAligned A (m :: ms) (memberOffsets 0 (m :: ms))).isEmpty = false := by
        simp [memberOffsets, gcdAligned]
      simp only [structSA, hne', Bool.false_eq_true, ite_false, hmax, hjp]

/-! ## 3. The emitted WGSL text reproduces the compiler's layout (std430)

`Supported` is the set of Slang types the emitter has WGSL spellings for:
scalars `bool`, `int`, `uint`, `float`, `half`, vectors of 2 to 4 of them,
matrices with 2 to 4 rows and columns, non-empty arrays and structs. -/

mutual
def Supported : Ty → Prop
  | .scalar s => (wScalar s).isSome
  | .vector s n => (wScalar s).isSome ∧ 2 ≤ n ∧ n ≤ 4
  | .matrix s r c => (wScalar s).isSome ∧ (2 ≤ r ∧ r ≤ 4) ∧ (2 ≤ c ∧ c ≤ 4)
  | .array e n => 1 ≤ n ∧ Supported e
  | .struct fs => fs ≠ [] ∧ SupportedList fs
def SupportedList : List Ty → Prop
  | [] => True
  | f :: fs => Supported f ∧ SupportedList fs
end

mutual
theorem supported_wf : ∀ t : Ty, Supported t → t.WF
  | .scalar _, _ => trivial
  | .vector _ _, h => by simp only [Supported] at h; simp only [Ty.WF]; omega
  | .matrix _ _ _, h => by simp only [Supported] at h; simp only [Ty.WF]; omega
  | .array e _, h => by
      simp only [Supported] at h; simp only [Ty.WF]; exact ⟨h.1, supported_wf e h.2⟩
  | .struct fs, h => by
      simp only [Supported] at h; simp only [Ty.WF]; exact ⟨h.1, supportedList_wf fs h.2⟩
theorem supportedList_wf : ∀ fs : List Ty, SupportedList fs → Ty.WFList fs
  | [], _ => trivial
  | f :: fs, h => by
      simp only [SupportedList] at h; simp only [Ty.WFList]
      exact ⟨supported_wf f h.1, supportedList_wf fs h.2⟩
end

theorem fe_layoutFields_length (r : FrontEnd.Rules) (cm : Bool) :
    ∀ fs : List Ty, (FrontEnd.layoutFields r cm fs).length = fs.length
  | [] => rfl
  | f :: fs => by simp [FrontEnd.layoutFields, fe_layoutFields_length r cm fs]

/-- The front-end struct loop, for fields of non-zero size, is the W3C member
placement with the members' own alignments. -/
theorem addFields_eq : ∀ (s : SizeAlign) (Fs : List SizeAlign), (∀ F ∈ Fs, 0 < F.size) →
    FrontEnd.addFields FrontEnd.std430 s Fs =
      (memberOffsets s.size Fs, ⟨justPast s.size Fs, max s.align (maxAlign Fs)⟩)
  | s, [], _ => by simp [FrontEnd.addFields, memberOffsets, justPast, maxAlign]
  | s, F :: Fs, h => by
      have hF : (F.size == 0) = false := by
        have := h F (List.mem_cons_self ..); simp; omega
      have ih := addFields_eq ⟨alignUp s.size F.align + F.size, max s.align F.align⟩ Fs
        (fun x hx => h x (List.mem_cons_of_mem _ hx))
      simp only [FrontEnd.addFields, hF, Bool.false_eq_true, ite_false]
      show (_ :: (FrontEnd.addFields FrontEnd.std430
          ⟨alignUp s.size F.align + F.size, max s.align F.align⟩ Fs).1,
        (FrontEnd.addFields FrontEnd.std430
          ⟨alignUp s.size F.align + F.size, max s.align F.align⟩ Fs).2) = _
      rw [ih]
      simp only [memberOffsets, justPast, maxAlign, Nat.max_assoc]
      rfl

theorem relList_front :
    ∀ (Fs : List SizeAlign) (Is : List (SizeAlign × Bool)), RelList Fs Is →
      ∀ F ∈ Fs, Pow2 F.align ∧ 0 < F.size
  | [], _, _ => by simp
  | _ :: _, [], h => by simp [RelList] at h
  | F :: Fs, (I, c) :: Is, h => by
      intro G hG
      rcases List.mem_cons.mp hG with rfl | hG
      · exact ⟨h.1.align ▸ h.1.pow2, h.1.size_pos⟩
      · exact relList_front Fs Is h.2 G hG

theorem maxAlign_mem : ∀ (Fs : List SizeAlign), Fs ≠ [] → ∃ G ∈ Fs, maxAlign Fs = G.align
  | [], h => absurd rfl h
  | [F], _ => ⟨F, List.mem_cons_self .., by simp [maxAlign]⟩
  | F :: G :: Gs, _ => by
      obtain ⟨H, hH, he⟩ := maxAlign_mem (G :: Gs) (by simp)
      have hdef : maxAlign (F :: G :: Gs) = max F.align (maxAlign (G :: Gs)) := rfl
      rw [hdef]
      rcases Nat.le_total F.align (maxAlign (G :: Gs)) with hle | hle
      · rw [Nat.max_eq_right hle, he]; exact ⟨H, List.mem_cons_of_mem _ hH, rfl⟩
      · rw [Nat.max_eq_left hle]; exact ⟨F, List.mem_cons_self .., rfl⟩

/-- With power-of-two alignments, every field alignment divides the largest
one, and so divides any power of two at least as large. -/
theorem dvd_of_pow2_fields (Fs : List SizeAlign) (h : ∀ F ∈ Fs, Pow2 F.align)
    (B : Nat) (hB : Pow2 B) (hle : maxAlign Fs ≤ B) : ∀ F ∈ Fs, F.align ∣ B :=
  fun F hF => Pow2.dvd_of_le (h F hF) hB (Nat.le_trans (le_maxAlign Fs F hF) hle)

theorem pow2_maxAlign (Fs : List SizeAlign) (hne : Fs ≠ []) (h : ∀ F ∈ Fs, Pow2 F.align) :
    Pow2 (maxAlign Fs) := by
  obtain ⟨G, hG, he⟩ := maxAlign_mem Fs hne
  rw [he]; exact h G hG

/-- The W3C layout of the emitted array: `n` elements at stride
`roundUp(align, size)`, which is what the front end's GLSL array rule gives
after rounding. -/
theorem glslArray_eq (L : SizeAlign) (ha : 0 < L.align) {n : Nat} (hn : 1 ≤ n) :
    (FrontEnd.glslArray L n).1 = ⟨n * strideOf L, L.align⟩ := by
  have hn0 : (n == 0) = false := by simp; omega
  simp only [FrontEnd.glslArray, FrontEnd.defaultArray, hn0, Bool.false_eq_true, ite_false]
  have hd : L.align ∣ alignUp L.size L.align * (n - 1) :=
    Nat.dvd_trans (alignUp_dvd _ _) (Nat.dvd_mul_right _ _)
  rw [alignUp_add_of_dvd ha hd]
  simp only [strideOf, SizeAlign.mk.injEq, and_true]
  have : n = (n - 1) + 1 := by omega
  conv => rhs; rw [this]
  rw [Nat.add_mul, Nat.one_mul, Nat.mul_comm]

/-- A one-member wrapper struct `{ @align(a) data : T }` has the layout of `T`
when `a` is the alignment of `T` and divides its size. -/
theorem wrapper_layout (name : String) (inner : WTy) (L : SizeAlign) (hL : layout inner = some L)
    (ha : 0 < L.align) (hd : L.align ∣ L.size) :
    layout (wrapper name inner L.align) = some L := by
  simp only [wrapper, layout, memberLayouts, hL, memberSA, Option.getD_some, Option.getD_none,
    Option.bind_some]
  simp only [structSA, List.isEmpty_cons, Bool.false_eq_true, ite_false, maxAlign, justPast,
    alignUp_of_dvd ha (Nat.dvd_zero _), Nat.zero_add, Nat.max_zero, alignUp_of_dvd ha hd]

theorem scalar_emit (r : IR.Rules) (b cm : Bool) (s : Scalar) (h : (wScalar s).isSome) :
    layout (emit r b cm (.scalar s)) = some (scalarLayout 4 s) := by
  cases s <;> simp [wScalar] at h <;> rfl

theorem vector_emit (r : IR.Rules) (b cm : Bool) (s : Scalar) (n : Nat) (h : (wScalar s).isSome)
    (h2 : 2 ≤ n) (h4 : n ≤ 4) :
    layout (emit r b cm (.vector s n)) =
      some (FrontEnd.std430.vector s (scalarLayout 4 s) n) := by
  have : n = 2 ∨ n = 3 ∨ n = 4 := by omega
  rcases this with rfl | rfl | rfl <;> cases s <;> simp [wScalar] at h <;> rfl

theorem matrix_emit430 (cm : Bool) (s : Scalar) (r c : Nat) (h : (wScalar s).isSome)
    (hr : 2 ≤ r ∧ r ≤ 4) (hc : 2 ≤ c ∧ c ≤ 4) :
    layout (emit IR.std430 false cm (.matrix s r c)) =
      some (FrontEnd.layout FrontEnd.std430 cm (.matrix s r c)) := by
  have hr' : r = 2 ∨ r = 3 ∨ r = 4 := by omega
  have hc' : c = 2 ∨ c = 3 ∨ c = 4 := by omega
  rcases hr' with rfl | rfl | rfl <;> rcases hc' with rfl | rfl | rfl <;>
    cases s <;> simp [wScalar] at h <;> cases cm <;> decide

/-- The front-end std430 layout of a well-formed type has a power-of-two
alignment that divides its size. -/
theorem fe430_facts (cm : Bool) (t : Ty) (h : t.WF) :
    Pow2 (FrontEnd.layout FrontEnd.std430 cm t).align ∧
      (FrontEnd.layout FrontEnd.std430 cm t).align ∣ (FrontEnd.layout FrontEnd.std430 cm t).size ∨
    t.isComposite = false := by
  have hrel := std430_agree cm t h
  cases hc : t.isComposite
  · exact Or.inr rfl
  · left
    have hs := hrel.size
    rw [hc] at hs
    simp only [ite_true] at hs
    refine ⟨hrel.align ▸ hrel.pow2, ?_⟩
    rw [hs, hrel.align]
    exact alignUp_dvd _ _

mutual
/-- For every type the emitter has a WGSL spelling for, the WGSL text written
for a storage buffer (std430) has, under the W3C rules, exactly the size and
alignment the reflection model (front-end std430) gives; and by
`emit430_struct_offsets` every struct member sits at the reflected offset. -/
theorem emit430_layout (cm : Bool) :
    ∀ t : Ty, Supported t →
      layout (emit IR.std430 false cm t) = some (FrontEnd.layout FrontEnd.std430 cm t)
  | .scalar s, h => by
      simp only [Supported] at h
      rw [scalar_emit _ _ _ s h]; rfl
  | .vector s n, h => by
      simp only [Supported] at h
      rw [vector_emit _ _ _ s n h.1 h.2.1 h.2.2]; rfl
  | .matrix s r c, h => by
      simp only [Supported] at h
      exact matrix_emit430 cm s r c h.1 h.2.1 h.2.2
  | .array e n, h => by
      simp only [Supported] at h
      have ih := emit430_layout cm e h.2
      have hwf := supported_wf e h.2
      have hrel := std430_agree cm e hwf
      have ha : 0 < (FrontEnd.layout FrontEnd.std430 cm e).align := hrel.align ▸ hrel.pow2.pos
      have harr : layout (.array (emit IR.std430 false cm e) n) =
          some ⟨n * strideOf (FrontEnd.layout FrontEnd.std430 cm e),
                (FrontEnd.layout FrontEnd.std430 cm e).align⟩ := by
        simp only [layout, ih, Option.map_some]
      have hfe : FrontEnd.layout FrontEnd.std430 cm (.array e n) =
          ⟨n * strideOf (FrontEnd.layout FrontEnd.std430 cm e),
           (FrontEnd.layout FrontEnd.std430 cm e).align⟩ := by
        show (FrontEnd.glslArray _ n).1 = _
        exact glslArray_eq _ ha h.1
      have hIa : (IR.layout IR.std430 cm (.array e n)).align =
          (FrontEnd.layout FrontEnd.std430 cm e).align := by
        have hn0 : (n == 0) = false := by simp; omega
        simp only [IR.layout, IR.arrayOf, hn0, Bool.false_eq_true, ite_false, IR.std430]
        exact hrel.align.symm
      rw [hfe]
      simp only [emit]
      split
      · rw [hIa]
        apply wrapper_layout _ _ _ harr ha
        exact Nat.dvd_mul_left_of_dvd (alignUp_dvd _ _) n
      · exact harr
  | .struct fs, h => by
      simp only [Supported] at h
      exact (emit430_struct cm fs h.1 h.2).1
/-- The struct case, with the member offsets. -/
theorem emit430_struct (cm : Bool) (fs : List Ty) (hne : fs ≠ []) (h : SupportedList fs) :
    layout (emit IR.std430 false cm (.struct fs)) =
      some (FrontEnd.layout FrontEnd.std430 cm (.struct fs)) ∧
    (memberLayouts (emitFields IR.std430 false cm
        (IR.structLayout IR.std430 cm fs).total.align fs
        (IR.structLayout IR.std430 cm fs).offsets)).map (memberOffsets 0) =
      some (FrontEnd.structLayout FrontEnd.std430 cm fs).offsets := by
  have hwf : (Ty.struct fs).WF := ⟨hne, supportedList_wf fs h⟩
  have hrel := std430_agree cm (.struct fs) hwf
  have hoffs := std430_offsets_agree cm fs hwf
  have hfields := std430_fields_agree cm fs hwf.2
  have hfacts := relList_front _ _ hfields
  have hFne : FrontEnd.layoutFields FrontEnd.std430 cm fs ≠ [] := by
    cases fs with
    | nil => exact absurd rfl hne
    | cons f fs => simp [FrontEnd.layoutFields]
  -- the front-end loop
  have hadd := addFields_eq ⟨0, 1⟩ (FrontEnd.layoutFields FrontEnd.std430 cm fs)
    (fun F hF => (hfacts F hF).2)
  have hM := pow2_maxAlign _ hFne (fun F hF => (hfacts F hF).1)
  have hmax1 : max 1 (maxAlign (FrontEnd.layoutFields FrontEnd.std430 cm fs)) =
      maxAlign (FrontEnd.layoutFields FrontEnd.std430 cm fs) := Nat.max_eq_right hM.pos
  have hFE : FrontEnd.structLayout FrontEnd.std430 cm fs =
      { offsets := memberOffsets 0 (FrontEnd.layoutFields FrontEnd.std430 cm fs)
        total := ⟨alignUp (justPast 0 (FrontEnd.layoutFields FrontEnd.std430 cm fs))
                    (maxAlign (FrontEnd.layoutFields FrontEnd.std430 cm fs)),
                  maxAlign (FrontEnd.layoutFields FrontEnd.std430 cm fs)⟩ } := by
    show FrontEnd.structOf FrontEnd.std430 _ = _
    have hb : FrontEnd.std430.beginStruct = ⟨0, 1⟩ := rfl
    unfold FrontEnd.structOf
    rw [hb, hadd]
    show ({ offsets := memberOffsets 0 _,
            total := ⟨alignUp (justPast 0 _) (max 1 _), max 1 _⟩ } : StructLayout) = _
    rw [hmax1]
  -- the IR offsets and alignment the emitter reads
  have hIoffs : (IR.structLayout IR.std430 cm fs).offsets =
      memberOffsets 0 (FrontEnd.layoutFields FrontEnd.std430 cm fs) := by
    rw [← hoffs, hFE]
  have hIA : (IR.structLayout IR.std430 cm fs).total.align =
      maxAlign (FrontEnd.layoutFields FrontEnd.std430 cm fs) := by
    have := hrel.align
    show (IR.layout IR.std430 cm (.struct fs)).align = _
    rw [← this]
    show (FrontEnd.structLayout FrontEnd.std430 cm fs).total.align = _
    rw [hFE]
  have hml := emit430_fields cm (maxAlign (FrontEnd.layoutFields FrontEnd.std430 cm fs)) fs h
    (memberOffsets 0 (FrontEnd.layoutFields FrontEnd.std430 cm fs))
    (by rw [memberOffsets_length, fe_layoutFields_length])
  have hdiv := dvd_of_pow2_fields _ (fun F hF => (hfacts F hF).1) _ hM (Nat.le_refl _)
  have hgs := gcd_struct_layout _ hM.pos _ hFne
    (fun F hF => ⟨(hfacts F hF).1.pos, hdiv F hF⟩)
  rw [hIoffs, hIA]
  constructor
  · show layout (emit IR.std430 false cm (.struct fs)) = _
    simp only [emit]
    rw [hIoffs, hIA]
    simp only [layout, hml, Option.bind_some]
    rw [hgs.1]
    show _ = some (FrontEnd.structLayout FrontEnd.std430 cm fs).total
    rw [hFE]
  · rw [hml, Option.map_some, hgs.2, hFE]
/-- The member layouts of an emitted struct are the front-end field layouts
with the emitted `@align` values. -/
theorem emit430_fields (cm : Bool) (A : Nat) :
    ∀ (fs : List Ty), SupportedList fs → ∀ (os : List Nat),
      os.length = fs.length →
      memberLayouts (emitFields IR.std430 false cm A fs os) =
        some (gcdAligned A (FrontEnd.layoutFields FrontEnd.std430 cm fs) os)
  | [], _, [], _ => by simp [emitFields, memberLayouts, gcdAligned, FrontEnd.layoutFields]
  | [], _, _ :: _, hl => by simp at hl
  | _ :: _, _, [], hl => by simp at hl
  | f :: fs, h, o :: os, hl => by
      simp only [SupportedList] at h
      have ih := emit430_fields cm A fs h.2 os (by simpa using hl)
      have hf := emit430_layout cm f h.1
      simp only [emitFields, memberLayouts, hf, ih, memberSA, Option.getD_some, Option.getD_none,
        FrontEnd.layoutFields, gcdAligned]
end

/-- Every member offset of the WGSL struct written for a storage buffer equals
the offset reflection reports, for every struct over the supported types. -/
theorem emit430_offsets_agree (cm : Bool) (fs : List Ty) (hne : fs ≠ []) (h : SupportedList fs) :
    (memberLayouts (emitFields IR.std430 false cm
        (IR.structLayout IR.std430 cm fs).total.align fs
        (IR.structLayout IR.std430 cm fs).offsets)).map (memberOffsets 0) =
      some (FrontEnd.structLayout FrontEnd.std430 cm fs).offsets :=
  (emit430_struct cm fs hne h).2

/-! ## 4. The emitted WGSL text reproduces the compiler's layout (std140)

For uniform buffers the theorem holds over the 32-bit scalars; `half` is the
exception (section 5). -/

def ok32 (s : Scalar) : Bool := (wScalar s).isSome && s != .half

mutual
def Supported32 : Ty → Prop
  | .scalar s => ok32 s
  | .vector s n => ok32 s ∧ 2 ≤ n ∧ n ≤ 4
  | .matrix s r c => ok32 s ∧ (2 ≤ r ∧ r ≤ 4) ∧ (2 ≤ c ∧ c ≤ 4)
  | .array e n => 1 ≤ n ∧ Supported32 e
  | .struct fs => fs ≠ [] ∧ Supported32List fs
def Supported32List : List Ty → Prop
  | [] => True
  | f :: fs => Supported32 f ∧ Supported32List fs
end

theorem ok32_some {s : Scalar} (h : ok32 s) : (wScalar s).isSome := by
  cases s <;> simp_all [ok32, wScalar]

mutual
theorem supported32_sup : ∀ t : Ty, Supported32 t → Supported t
  | .scalar _, h => by simp only [Supported32] at h; exact ok32_some h
  | .vector _ _, h => by simp only [Supported32] at h; exact ⟨ok32_some h.1, h.2⟩
  | .matrix _ _ _, h => by simp only [Supported32] at h; exact ⟨ok32_some h.1, h.2⟩
  | .array e _, h => by simp only [Supported32] at h; exact ⟨h.1, supported32_sup e h.2⟩
  | .struct fs, h => by simp only [Supported32] at h; exact ⟨h.1, supported32List_sup fs h.2⟩
theorem supported32List_sup : ∀ fs : List Ty, Supported32List fs → SupportedList fs
  | [], _ => trivial
  | f :: fs, h => by
      simp only [Supported32List] at h
      exact ⟨supported32_sup f h.1, supported32List_sup fs h.2⟩
end

theorem matrix_emit140 (cm : Bool) (s : Scalar) (r c : Nat) (h : ok32 s)
    (hr : 2 ≤ r ∧ r ≤ 4) (hc : 2 ≤ c ∧ c ≤ 4) :
    layout (emit IR.std140 true cm (.matrix s r c)) =
      some (FrontEnd.layout FrontEnd.std140 cm (.matrix s r c)) := by
  have hr' : r = 2 ∨ r = 3 ∨ r = 4 := by omega
  have hc' : c = 2 ∨ c = 3 ∨ c = 4 := by omega
  rcases hr' with rfl | rfl | rfl <;> rcases hc' with rfl | rfl | rfl <;>
    cases s <;> simp [ok32, wScalar] at h <;> cases cm <;> decide

/-- Under std140 the IR alignment of an array, matrix or struct is a multiple of 16. -/
theorem ir140_align16 (cm : Bool) (t : Ty) (h : t.WF) (hc : t.isComposite = true) :
    16 ∣ (IR.layout IR.std140 cm t).align := by
  cases t with
  | scalar => simp [Ty.isComposite] at hc
  | vector => simp [Ty.isComposite] at hc
  | matrix s r c =>
      simp only [Ty.WF] at h
      simp only [IR.layout]
      split <;>
      · have hn0 : ∀ k, 1 ≤ k → (k == 0) = false := by intro k hk; simp; omega
        simp only [IR.arrayOf, hn0 _ h.1.1, hn0 _ h.2.1, Bool.false_eq_true, ite_false, IR.std140]
        exact alignUp_dvd _ _
  | array e n =>
      simp only [Ty.WF] at h
      have hn0 : (n == 0) = false := by simp; omega
      simp only [IR.layout, IR.arrayOf, hn0, Bool.false_eq_true, ite_false, IR.std140]
      exact alignUp_dvd _ _
  | struct fs =>
      simp only [IR.layout, IR.structOf, IR.std140]
      exact alignUp_dvd _ _

/-- For a composite type the front-end std140 alignment is a power of two of at
least 16, so `max align 16` is the alignment itself. -/
theorem fe140_max16 (cm : Bool) (t : Ty) (h : t.WF) (hc : t.isComposite = true) :
    max (FrontEnd.layout FrontEnd.std140 cm t).align 16 = (FrontEnd.layout FrontEnd.std140 cm t).align := by
  have hrel := std140_agree cm t h
  have h16 := ir140_align16 cm t h hc
  rw [hrel.align]
  exact Nat.max_eq_left (Nat.le_of_dvd hrel.pow2.pos h16)

/-- The W3C layout of `array<vec4<T>, n>` wrapped in a struct with `@align(16)`. -/
theorem vec4_wrapper (name : String) (w : WScalar) (hw : w ≠ .f16) (n : Nat) :
    layout (wrapper name (.array (.vec w 4) n) 16) = some ⟨n * 16, 16⟩ := by
  have hv : layout (.array (.vec w 4) n) = some ⟨n * 16, 16⟩ := by
    cases w <;> first | exact absurd rfl hw | rfl
  exact wrapper_layout name _ ⟨n * 16, 16⟩ hv (by show 0 < 16; decide) (Nat.dvd_mul_left 16 n)

/-- `count16` for a 32-bit scalar is 4: the emitter pads every array element
and matrix column to a `vec4`. -/
theorem count16_32 (s : Scalar) (w : WScalar) (hw : wScalar s = some w) (h : ok32 s) (k : Nat)
    (h1 : 1 ≤ k) (h4 : k ≤ 4) : count16 w k = 4 := by
  have : k = 1 ∨ k = 2 ∨ k = 3 ∨ k = 4 := by omega
  cases s <;> simp [ok32, wScalar] at h hw <;> subst hw <;> rcases this with rfl | rfl | rfl | rfl <;> decide

/-- The element layout `L` of an array of 32-bit scalars or vectors under the
front end's std140 rule, and the IR's composite alignment for it. -/
def leaf (s : Scalar) (k : Nat) : SizeAlign :=
  if k == 1 then scalarLayout 4 s else FrontEnd.std430.vector s (scalarLayout 4 s) k

theorem leaf_facts (s : Scalar) (h : ok32 s) (k : Nat) (h1 : 1 ≤ k) (h4 : k ≤ 4) :
    0 < max (leaf s k).align 16 ∧ strideOf ⟨(leaf s k).size, max (leaf s k).align 16⟩ = 16 ∧
    max (leaf s k).align 16 = 16 ∧
    (IR.std140.alignComposite (if k == 1 then scalarLayout 4 s
      else IR.std140.vector (scalarLayout 4 s) k)).align = 16 := by
  have : k = 1 ∨ k = 2 ∨ k = 3 ∨ k = 4 := by omega
  cases s <;> simp [ok32, wScalar] at h <;> rcases this with rfl | rfl | rfl | rfl <;> decide

/-- Arrays of 32-bit scalars (`k = 1`) or vectors under std140: the emitter
writes `struct { @align(16) data : array<vec4<T>, n> }`, which has the front
end's size `16 n` and alignment 16. -/
theorem array_leaf140 (cm : Bool) (s : Scalar) (k n : Nat) (h : ok32 s) (h1 : 1 ≤ k) (h4 : k ≤ 4)
    (hn : 1 ≤ n) :
    layout (emit IR.std140 true cm (.array (if k == 1 then .scalar s else .vector s k) n)) =
      some (FrontEnd.layout FrontEnd.std140 cm (.array (if k == 1 then .scalar s else .vector s k) n)) := by
  obtain ⟨hpos, hstride, hmax, hir⟩ := leaf_facts s h k h1 h4
  have hn0 : (n == 0) = false := by simp; omega
  obtain ⟨w, hw⟩ : ∃ w, wScalar s = some w := Option.isSome_iff_exists.mp (ok32_some h)
  have hw16 : w ≠ .f16 := by cases s <;> simp [ok32, wScalar] at h hw <;> subst hw <;> decide
  have hc := count16_32 s w hw h k h1 h4
  have hc1 := count16_32 s w hw h 1 (Nat.le_refl _) (by decide)
  have hfe : FrontEnd.layout FrontEnd.std140 cm (.array (if k == 1 then .scalar s else .vector s k) n) =
      ⟨n * 16, 16⟩ := by
    have hl : FrontEnd.layout FrontEnd.std140 cm (if k == 1 then .scalar s else .vector s k) = leaf s k := by
      unfold leaf; split <;> rfl
    show (FrontEnd.glslArray ⟨_, max _ 16⟩ n).1 = _
    rw [hl, glslArray_eq _ hpos hn, hstride, hmax]
  have hIa : (IR.layout IR.std140 cm (.array (if k == 1 then .scalar s else .vector s k) n)).align = 16 := by
    have hl : IR.layout IR.std140 cm (if k == 1 then .scalar s else .vector s k) =
        (if k == 1 then scalarLayout 4 s else IR.std140.vector (scalarLayout 4 s) k) := by
      split <;> rfl
    simp only [IR.layout, IR.arrayOf, hn0, Bool.false_eq_true, ite_false]
    rw [hl]; exact hir
  rw [hfe]
  by_cases hk : k = 1
  · subst hk
    simp only [beq_self_eq_true, ite_true] at hIa ⊢
    simp only [emit, hw, hIa, hc1]
    exact vec4_wrapper _ _ hw16 n
  · have hk' : (k == 1) = false := by simp; omega
    simp only [hk', Bool.false_eq_true, ite_false] at hIa ⊢
    simp only [emit, hw, hIa, hc]
    exact vec4_wrapper _ _ hw16 n

/-- Arrays of arrays, matrices and structs under std140: the emitter wraps
`array<emit e, n>` in a struct `@align`ed to the array's IR alignment, which is
the element's alignment (a multiple of 16). -/
theorem array_composite140 (cm : Bool) (e : Ty) (n : Nat) (hn : 1 ≤ n) (hwf : e.WF)
    (hc : e.isComposite = true)
    (ih : layout (emit IR.std140 true cm e) = some (FrontEnd.layout FrontEnd.std140 cm e))
    (hemit : emit IR.std140 true cm (.array e n) =
      wrapper "_Array" (.array (emit IR.std140 true cm e) n) (IR.layout IR.std140 cm (.array e n)).align) :
    layout (emit IR.std140 true cm (.array e n)) =
      some (FrontEnd.layout FrontEnd.std140 cm (.array e n)) := by
  have hrel := std140_agree cm e hwf
  have hmax := fe140_max16 cm e hwf hc
  have h16 := ir140_align16 cm e hwf hc
  have ha : 0 < (FrontEnd.layout FrontEnd.std140 cm e).align := hrel.align ▸ hrel.pow2.pos
  have hn0 : (n == 0) = false := by simp; omega
  have hIa : (IR.layout IR.std140 cm (.array e n)).align = (FrontEnd.layout FrontEnd.std140 cm e).align := by
    have : (IR.layout IR.std140 cm (.array e n)).align = alignUp (IR.layout IR.std140 cm e).align 16 := by
      simp only [IR.layout, IR.arrayOf, hn0, Bool.false_eq_true, ite_false]; rfl
    rw [this, alignUp_of_dvd (by decide) h16, hrel.align]
  have hfe : FrontEnd.layout FrontEnd.std140 cm (.array e n) =
      ⟨n * strideOf (FrontEnd.layout FrontEnd.std140 cm e), (FrontEnd.layout FrontEnd.std140 cm e).align⟩ := by
    show (FrontEnd.glslArray ⟨_, max _ 16⟩ n).1 = _
    rw [hmax]
    exact glslArray_eq _ ha hn
  have harr : layout (.array (emit IR.std140 true cm e) n) =
      some ⟨n * strideOf (FrontEnd.layout FrontEnd.std140 cm e), (FrontEnd.layout FrontEnd.std140 cm e).align⟩ := by
    simp only [layout, ih, Option.map_some]
  rw [hemit, hIa, hfe]
  exact wrapper_layout _ _ _ harr ha (Nat.dvd_mul_left_of_dvd (alignUp_dvd _ _) n)

mutual
/-- For every type over the 32-bit scalars, the WGSL text written for a uniform
buffer (std140) has, under the W3C rules, exactly the size and alignment the
reflection model (front-end std140) gives; by `emit140_struct` every struct
member sits at the reflected offset. -/
theorem emit140_layout (cm : Bool) :
    ∀ t : Ty, Supported32 t →
      layout (emit IR.std140 true cm t) = some (FrontEnd.layout FrontEnd.std140 cm t)
  | .scalar s, h => by
      simp only [Supported32] at h
      rw [scalar_emit _ _ _ s (ok32_some h)]; rfl
  | .vector s n, h => by
      simp only [Supported32] at h
      rw [vector_emit _ _ _ s n (ok32_some h.1) h.2.1 h.2.2]; rfl
  | .matrix s r c, h => by
      simp only [Supported32] at h
      exact matrix_emit140 cm s r c h.1 h.2.1 h.2.2
  | .array e n, h => by
      simp only [Supported32] at h
      have hwf := supported_wf e (supported32_sup e h.2)
      cases e with
      | scalar s =>
          simp only [Supported32] at h
          have := array_leaf140 cm s 1 n h.2 (by omega) (by omega) h.1
          simpa only [beq_self_eq_true, ite_true] using this
      | vector s k =>
          simp only [Supported32] at h
          have hk' : (k == 1) = false := by simp; omega
          have := array_leaf140 cm s k n h.2.1 (by omega) h.2.2.2 h.1
          simpa only [hk', Bool.false_eq_true, ite_false] using this
      | matrix s r c =>
          exact array_composite140 cm _ n h.1 hwf rfl (emit140_layout cm _ h.2) rfl
      | array e m =>
          exact array_composite140 cm _ n h.1 hwf rfl (emit140_layout cm _ h.2) rfl
      | struct fs =>
          exact array_composite140 cm _ n h.1 hwf rfl (emit140_layout cm _ h.2) rfl
  | .struct fs, h => by
      simp only [Supported32] at h
      exact (emit140_struct cm fs h.1 h.2).1
theorem emit140_struct (cm : Bool) (fs : List Ty) (hne : fs ≠ []) (h : Supported32List fs) :
    layout (emit IR.std140 true cm (.struct fs)) =
      some (FrontEnd.layout FrontEnd.std140 cm (.struct fs)) ∧
    (memberLayouts (emitFields IR.std140 true cm
        (IR.structLayout IR.std140 cm fs).total.align fs
        (IR.structLayout IR.std140 cm fs).offsets)).map (memberOffsets 0) =
      some (FrontEnd.structLayout FrontEnd.std140 cm fs).offsets := by
  have hsup : SupportedList fs := supported32List_sup fs h
  have hwf : (Ty.struct fs).WF := ⟨hne, supportedList_wf fs hsup⟩
  have hrel := std140_agree cm (.struct fs) hwf
  have hoffs := std140_offsets_agree cm fs hwf
  have hfields := std140_fields_agree cm fs hwf.2
  have hfacts := relList_front _ _ hfields
  have hFne : FrontEnd.layoutFields FrontEnd.std140 cm fs ≠ [] := by
    cases fs with
    | nil => exact absurd rfl hne
    | cons f fs => simp [FrontEnd.layoutFields]
  have hadd := addFields_eq ⟨0, 16⟩ (FrontEnd.layoutFields FrontEnd.std140 cm fs)
    (fun F hF => (hfacts F hF).2)
  have hM := pow2_maxAlign _ hFne (fun F hF => (hfacts F hF).1)
  have hB : Pow2 (max 16 (maxAlign (FrontEnd.layoutFields FrontEnd.std140 cm fs))) := Pow2.max pow2_16 hM
  have hFE : FrontEnd.structLayout FrontEnd.std140 cm fs =
      { offsets := memberOffsets 0 (FrontEnd.layoutFields FrontEnd.std140 cm fs)
        total := ⟨alignUp (justPast 0 (FrontEnd.layoutFields FrontEnd.std140 cm fs))
                    (max 16 (maxAlign (FrontEnd.layoutFields FrontEnd.std140 cm fs))),
                  max 16 (maxAlign (FrontEnd.layoutFields FrontEnd.std140 cm fs))⟩ } := by
    show FrontEnd.structOf FrontEnd.std140 _ = _
    have hb : FrontEnd.std140.beginStruct = ⟨0, 16⟩ := rfl
    unfold FrontEnd.structOf
    rw [hb, addFields_std140, hadd]
    rfl
  have hIoffs : (IR.structLayout IR.std140 cm fs).offsets =
      memberOffsets 0 (FrontEnd.layoutFields FrontEnd.std140 cm fs) := by
    rw [← hoffs, hFE]
  have hIA : (IR.structLayout IR.std140 cm fs).total.align =
      max 16 (maxAlign (FrontEnd.layoutFields FrontEnd.std140 cm fs)) := by
    have := hrel.align
    show (IR.layout IR.std140 cm (.struct fs)).align = _
    rw [← this]
    show (FrontEnd.structLayout FrontEnd.std140 cm fs).total.align = _
    rw [hFE]
  have hml := emit140_fields cm (max 16 (maxAlign (FrontEnd.layoutFields FrontEnd.std140 cm fs))) fs h
    (memberOffsets 0 (FrontEnd.layoutFields FrontEnd.std140 cm fs))
    (by rw [memberOffsets_length, fe_layoutFields_length])
  have hdiv := dvd_of_pow2_fields _ (fun F hF => (hfacts F hF).1) _ hB (Nat.le_max_right ..)
  have hgs := gcd_struct_layout _ hB.pos _ hFne
    (fun F hF => ⟨(hfacts F hF).1.pos, hdiv F hF⟩)
  rw [hIoffs, hIA]
  constructor
  · show layout (emit IR.std140 true cm (.struct fs)) = _
    simp only [emit]
    rw [hIoffs, hIA]
    simp only [layout, hml, Option.bind_some]
    rw [hgs.1]
    show _ = some (FrontEnd.structLayout FrontEnd.std140 cm fs).total
    rw [hFE]
  · rw [hml, Option.map_some, hgs.2, hFE]
theorem emit140_fields (cm : Bool) (A : Nat) :
    ∀ (fs : List Ty), Supported32List fs → ∀ (os : List Nat),
      os.length = fs.length →
      memberLayouts (emitFields IR.std140 true cm A fs os) =
        some (gcdAligned A (FrontEnd.layoutFields FrontEnd.std140 cm fs) os)
  | [], _, [], _ => by simp [emitFields, memberLayouts, gcdAligned, FrontEnd.layoutFields]
  | [], _, _ :: _, hl => by simp at hl
  | _ :: _, _, [], hl => by simp at hl
  | f :: fs, h, o :: os, hl => by
      simp only [Supported32List] at h
      have ih := emit140_fields cm A fs h.2 os (by simpa using hl)
      have hf := emit140_layout cm f h.1
      simp only [emitFields, memberLayouts, hf, ih, memberSA, Option.getD_some, Option.getD_none,
        FrontEnd.layoutFields, gcdAligned]
end

/-- Every member offset of the WGSL struct written for a uniform buffer equals
the offset reflection reports, for every struct over the 32-bit scalars. -/
theorem emit140_offsets_agree (cm : Bool) (fs : List Ty) (hne : fs ≠ []) (h : Supported32List fs) :
    (memberLayouts (emitFields IR.std140 true cm
        (IR.structLayout IR.std140 cm fs).total.align fs
        (IR.structLayout IR.std140 cm fs).offsets)).map (memberOffsets 0) =
      some (FrontEnd.structLayout FrontEnd.std140 cm fs).offsets :=
  (emit140_struct cm fs hne h).2

/-! ## 5. Where the emitted text and the compiler disagree -/

/-- An array of `half` in a uniform buffer is written as
`struct { @align(16) data : array<vec8<f16>, 2> }`: `count16 f16 1 = 8`, and
`vec8` is not a WGSL type, so the W3C table gives no layout, while reflection
reports size 32, alignment 16. -/
theorem half_array_uniform_no_layout (cm : Bool) :
    emit IR.std140 true cm (.array (.scalar .half) 2) =
      wrapper "_Array_std140" (.array (.vec .f16 8) 2) 16 ∧
    layout (emit IR.std140 true cm (.array (.scalar .half) 2)) = none ∧
    FrontEnd.layout FrontEnd.std140 cm (.array (.scalar .half) 2) = ⟨32, 16⟩ := by
  cases cm <;> exact ⟨rfl, by decide, by decide⟩

/-- The same for each column of a `half` matrix in a uniform buffer. -/
theorem half_matrix_uniform_no_layout (cm : Bool) :
    layout (emit IR.std140 true cm (.matrix .half 2 2)) = none ∧
    FrontEnd.layout FrontEnd.std140 cm (.matrix .half 2 2) = ⟨32, 16⟩ := by
  cases cm <;> decide

/-- `-fvk-use-dx-layout` on WGSL: for `struct S { float a; float3 b; float c[2];
float d; }` in a constant buffer, the IR uses the D3D constant-buffer rule
(offsets 0, 4, 16, 36), the emitted text (`@align(16) a`, `@align(4) b`,
`@align(16) c : array<f32, 2>`, `@align(4) d`) is laid out by the W3C rules at
0, 4, 16, 24, and reflection keeps std140: 0, 16, 32, 64. Three answers. -/
theorem dx_layout_three_answers (cm : Bool) :
    let fs : List Ty := [.scalar .float, .vector .float 3, .array (.scalar .float) 2, .scalar .float]
    let l := IR.structLayout IR.d3dConstantBuffer cm fs
    l.offsets = [0, 4, 16, 36] ∧
    (memberLayouts (emitFields IR.d3dConstantBuffer false cm l.total.align fs l.offsets)).map
        (memberOffsets 0) = some [0, 4, 16, 24] ∧
    (FrontEnd.structLayout FrontEnd.std140 cm fs).offsets = [0, 16, 32, 64] := by
  cases cm <;> decide

mutual
/-- `HostShareable` (§ 6.5.2): no `bool` anywhere, and the table defines a layout. -/
def hostShareable : WTy → Bool
  | .scalar s => s != .bool
  | .atomic s => s == .i32 || s == .u32
  | .vec s n => s != .bool && (vecSA s n).isSome
  | .mat s c r => (matSA s c r).isSome
  | .array e n => n != 0 && hostShareable e
  | .rtArray e => hostShareable e
  | .struct _ ms => !ms.isEmpty && hostShareableMembers ms
  | .other _ => false
def hostShareableMembers : List (WTy × Option Nat × Option Nat) → Bool
  | [] => true
  | (t, _, _) :: ms => hostShareable t && hostShareableMembers ms
end

/-- A Slang `bool` field in any buffer is written as WGSL `bool`, which is not
host-shareable, so no struct containing one is a valid buffer store type. -/
theorem bool_field_not_host_shareable (r : IR.Rules) (b cm : Bool) (fs : List Ty)
    (h : Ty.scalar .bool ∈ fs) :
    ∀ A os, os.length = fs.length →
      hostShareableMembers (emitFields r b cm A fs os) = false := by
  intro A os hl
  induction fs generalizing os with
  | nil => simp at h
  | cons f fs ih =>
      cases os with
      | nil => simp at hl
      | cons o os =>
          simp only [emitFields, hostShareableMembers]
          rcases List.mem_cons.mp h with rfl | h
          · simp [emit, wScalar, hostShareable]
          · rw [ih h os (by simpa using hl), Bool.and_false]

end Slang.Layout.Wgsl

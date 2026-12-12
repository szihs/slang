/-
Facts about the layout models that hold for every struct, proved rather than
tested.

1. Rounding (`alignUp`).
2. Under each of the seven IR rule sets, every field starts on a multiple of
   its alignment and no two fields overlap.
3. The Slang spec states the natural struct layout twice. The two statements
   disagree on some structs, and agree whenever no field is less aligned than
   a field before it.
4. The spec's prose, the IR natural rules and the front-end default rules
   compute the same struct layout.
-/
import Slang.Layout.Basic
import Slang.Layout.IR
import Slang.Layout.FrontEnd
import Slang.Layout.Spec

namespace Slang.Layout

/-! ## 1. Rounding -/

theorem le_alignUp (x : Nat) {a : Nat} (ha : 0 < a) : x ≤ alignUp x a := by
  unfold alignUp
  have h1 := Nat.div_add_mod (x + a - 1) a
  have h2 := Nat.mod_lt (x + a - 1) ha
  rw [Nat.mul_comm]
  omega

theorem alignUp_lt (x : Nat) {a : Nat} (ha : 0 < a) : alignUp x a < x + a := by
  unfold alignUp
  have h1 := Nat.div_add_mod (x + a - 1) a
  rw [Nat.mul_comm]
  omega

theorem alignUp_mod (x a : Nat) : alignUp x a % a = 0 := by
  simp [alignUp]

theorem alignUp_dvd (x a : Nat) : a ∣ alignUp x a :=
  Nat.dvd_mul_left a _

theorem alignUp_mono {x y : Nat} (a : Nat) (h : x ≤ y) : alignUp x a ≤ alignUp y a := by
  unfold alignUp
  exact Nat.mul_le_mul_right a (Nat.div_le_div_right (by omega))

/-- A multiple of `a` is already rounded. -/
theorem alignUp_of_dvd {x a : Nat} (ha : 0 < a) (h : a ∣ x) : alignUp x a = x := by
  obtain ⟨k, rfl⟩ := h
  unfold alignUp
  have : (a * k + a - 1) / a = k := by
    rw [Nat.add_sub_assoc ha, Nat.mul_add_div ha]
    simp [Nat.div_eq_of_lt (Nat.sub_lt ha Nat.one_pos)]
  rw [this, Nat.mul_comm]

/-- `alignUp x a` is the least multiple of `a` that is at least `x`. -/
theorem alignUp_le_of_dvd {x m a : Nat} (ha : 0 < a) (hm : a ∣ m) (hx : x ≤ m) :
    alignUp x a ≤ m := by
  have := alignUp_mono a hx
  rwa [alignUp_of_dvd ha hm] at this

/-- Rounding passes through an aligned offset. -/
theorem alignUp_add_of_dvd {m a : Nat} (ha : 0 < a) (hm : a ∣ m) (x : Nat) :
    alignUp (m + x) a = m + alignUp x a := by
  obtain ⟨k, rfl⟩ := hm
  unfold alignUp
  have : a * k + x + a - 1 = a * k + (x + a - 1) := by omega
  rw [this, Nat.mul_add_div ha, Nat.add_mul, Nat.mul_comm k a]

/-- Rounding to `a` and then to a multiple of `a` is rounding to the multiple. -/
theorem alignUp_alignUp_of_dvd {a b : Nat} (ha : 0 < a) (hb : 0 < b) (h : a ∣ b) (x : Nat) :
    alignUp (alignUp x a) b = alignUp x b := by
  apply Nat.le_antisymm
  · apply alignUp_le_of_dvd hb (alignUp_dvd x b)
    exact alignUp_le_of_dvd ha (Nat.dvd_trans h (alignUp_dvd x b)) (le_alignUp x hb)
  · exact alignUp_mono b (le_alignUp x ha)

/-! ## 2. IR rules: fields are aligned and do not overlap -/

namespace IR

/-- A rule set never moves a field backwards. The side condition matches how
the struct loop calls `adjustOffset`: the last field's alignment is zero only
before the first field, when the offset is zero too. -/
def Rules.Forward (r : Rules) : Prop :=
  ∀ off size lastComposite lastAlign,
    (0 < lastAlign ∨ off = 0) → off ≤ r.adjustOffset off size lastComposite lastAlign

theorem natural_forward : natural.Forward := by
  intro off size lc la _; exact Nat.le_refl _

theorem c_forward : c.Forward := by
  intro off size lc la h
  rcases h with h | h
  · exact le_alignUp off h
  · simp [h]

theorem cuda_forward : cuda.Forward := c_forward

theorem llvm_forward : llvm.Forward := c_forward

theorem d3dConstantBuffer_forward : d3dConstantBuffer.Forward := by
  intro off size lc la _
  show off ≤ if off / 16 != (off + size - 1) / 16 then alignUp off 16 else off
  split
  · exact le_alignUp off (by decide)
  · exact Nat.le_refl _

theorem std430_forward : std430.Forward := by
  intro off size lc la h
  show off ≤ if lc then alignUp off la else off
  split
  · rcases h with h | h
    · exact le_alignUp off h
    · simp [h]
  · exact Nat.le_refl _

theorem std140_forward : std140.Forward := std430_forward

/-- `AllAligned offsets fields`: every offset is a multiple of the alignment of
its field. -/
def AllAligned : List Nat → List (SizeAlign × Bool) → Prop
  | [], [] => True
  | off :: offs, f :: fs => off % f.1.align = 0 ∧ AllAligned offs fs
  | _, _ => False

/-- Every field offset is a multiple of that field's alignment. This needs no
assumption about the rule set: the struct loop rounds last. -/
theorem fieldOffsets_aligned (r : Rules) :
    ∀ (fs : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      AllAligned (fieldOffsets r cur lc la fs) fs
  | [], _, _, _ => trivial
  | (_, _) :: fs, _, _, _ => ⟨alignUp_mod _ _, fieldOffsets_aligned r fs _ _ _⟩

/-- `InOrder lo offsets fields`: each field starts at or after `lo`, and at or
after the end of the field before it. -/
def InOrder : Nat → List Nat → List (SizeAlign × Bool) → Prop
  | _, [], [] => True
  | lo, off :: offs, f :: fs => lo ≤ off ∧ InOrder (off + f.1.size) offs fs
  | _, _, _ => False

/-- Under a rule set that never moves a field backwards, fields do not overlap. -/
theorem fieldOffsets_inOrder {r : Rules} (hr : r.Forward) :
    ∀ (fs : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      (0 < la ∨ cur = 0) → (∀ f ∈ fs, 0 < f.1.align) →
      InOrder cur (fieldOffsets r cur lc la fs) fs
  | [], _, _, _, _, _ => trivial
  | (f, comp) :: fs, cur, lc, la, h, hfs => by
      have hf : 0 < f.align := hfs (f, comp) (List.mem_cons_self ..)
      refine ⟨Nat.le_trans (hr cur f.size lc la h) (le_alignUp _ hf), ?_⟩
      exact fieldOffsets_inOrder hr fs _ comp f.align (Or.inl hf)
        (fun g hg => hfs g (List.mem_cons_of_mem _ hg))

/-- The seven IR rule sets all lay fields out in order, without overlap. -/
theorem structOf_inOrder {r : Rules}
    (hr : r = natural ∨ r = c ∨ r = cuda ∨ r = d3dConstantBuffer ∨ r = std430 ∨ r = std140 ∨
      r = llvm)
    (fields : List (SizeAlign × Bool)) (hfs : ∀ f ∈ fields, 0 < f.1.align) :
    InOrder 0 (structOf r fields).offsets fields := by
  have hfwd : r.Forward := by
    rcases hr with h | h | h | h | h | h | h <;> subst h
    · exact natural_forward
    · exact c_forward
    · exact cuda_forward
    · exact d3dConstantBuffer_forward
    · exact std430_forward
    · exact std140_forward
    · exact llvm_forward
  exact fieldOffsets_inOrder hfwd fields 0 false 0 (Or.inr rfl) hfs

end IR

/-! ## 3. The spec's two statements of natural struct layout -/

namespace Spec

/-- The two statements disagree on `struct { double d; uint8_t a; uint8_t b; }`:
the prose puts `b` at offset 9, the algorithm at offset 16. -/
theorem prose_ne_algorithm :
    proseStruct [⟨8, 8⟩, ⟨1, 1⟩, ⟨1, 1⟩] ≠ algorithmStruct [⟨8, 8⟩, ⟨1, 1⟩, ⟨1, 1⟩] := by
  decide

example : (proseStruct [⟨8, 8⟩, ⟨1, 1⟩, ⟨1, 1⟩]).offsets = [0, 8, 9] := by decide
example : (algorithmStruct [⟨8, 8⟩, ⟨1, 1⟩, ⟨1, 1⟩]).offsets = [0, 8, 16] := by decide

/-- No field is less aligned than `a` or than a field before it. -/
def NonDecreasing : Nat → List SizeAlign → Prop
  | _, [] => True
  | a, f :: fs => a ≤ f.align ∧ NonDecreasing f.align fs

theorem one_le_maxAlign : ∀ fs : List SizeAlign, 1 ≤ maxAlign fs
  | [] => Nat.le_refl 1
  | _ :: fs => Nat.le_trans (one_le_maxAlign fs) (Nat.le_max_right ..)

theorem algorithmFields_of_nonDecreasing :
    ∀ (fs : List SizeAlign) (cur a : Nat), NonDecreasing a fs →
      (algorithmFields ⟨cur, a⟩ fs).1 = proseOffsets cur fs ∧
      (algorithmFields ⟨cur, a⟩ fs).2.size = proseEnd cur fs
  | [], _, _, _ => ⟨rfl, rfl⟩
  | f :: fs, cur, a, h => by
      have hmax : max a f.align = f.align := Nat.max_eq_right h.1
      have ih := algorithmFields_of_nonDecreasing fs (alignUp cur f.align + f.size) f.align h.2
      simp only [algorithmFields, proseOffsets, proseEnd, hmax]
      exact ⟨by rw [ih.1], ih.2⟩

/-- The algorithm's alignment is the largest field alignment, whatever the
order of the fields. -/
theorem algorithmFields_align :
    ∀ (fs : List SizeAlign) (cur a : Nat), 1 ≤ a →
      (algorithmFields ⟨cur, a⟩ fs).2.align = max a (maxAlign fs)
  | [], _, a, ha => by simp [algorithmFields, maxAlign]; omega
  | f :: fs, cur, a, ha => by
      have ih := algorithmFields_align fs (alignUp cur (max a f.align) + f.size) (max a f.align)
        (Nat.le_trans ha (Nat.le_max_left ..))
      simp only [algorithmFields, maxAlign]
      rw [ih, Nat.max_assoc]

/-- The two statements always give the same alignment. -/
theorem algorithm_align_eq_prose (fs : List SizeAlign) :
    (algorithmStruct fs).total.align = (proseStruct fs).total.align := by
  have h := algorithmFields_align fs 0 1 (Nat.le_refl 1)
  have h1 := one_le_maxAlign fs
  simp only [algorithmStruct, proseStruct, h]
  omega

/-- When no field is less aligned than a field before it, the two statements
describe the same layout. -/
theorem algorithm_eq_prose_of_nonDecreasing (fs : List SizeAlign) (h : NonDecreasing 1 fs) :
    algorithmStruct fs = proseStruct fs := by
  have h1 := algorithmFields_of_nonDecreasing fs 0 1 h
  have h2 := algorithm_align_eq_prose fs
  have h3 : (algorithmStruct fs).offsets = (proseStruct fs).offsets := h1.1
  have h4 : (algorithmStruct fs).total.size = (proseStruct fs).total.size := h1.2
  cases ha : algorithmStruct fs with
  | mk offs total =>
    cases hp : proseStruct fs with
    | mk offs' total' =>
      cases total; cases total'
      simp_all

end Spec

/-! ## 4. Spec prose = IR natural = front-end default, for structs -/

/-- The IR natural rules compute exactly the struct layout the spec's prose
describes. -/
theorem IR.natural_fieldOffsets_eq_prose :
    ∀ (fs : List (SizeAlign × Bool)) (cur : Nat) (lc : Bool) (la : Nat),
      IR.fieldOffsets IR.natural cur lc la fs = Spec.proseOffsets cur (fs.map (·.1)) ∧
      IR.fieldsEnd IR.natural cur lc la fs = Spec.proseEnd cur (fs.map (·.1))
  | [], _, _, _ => ⟨rfl, rfl⟩
  | (f, comp) :: fs, cur, lc, la => by
      have ih := IR.natural_fieldOffsets_eq_prose fs (alignUp cur f.align + f.size) comp f.align
      simp only [IR.fieldOffsets, IR.fieldsEnd, IR.place, IR.natural, List.map,
        Spec.proseOffsets, Spec.proseEnd]
      exact ⟨by rw [← ih.1]; rfl, by rw [← ih.2]; rfl⟩

theorem IR.fieldsAlign_eq_maxAlign :
    ∀ fs : List (SizeAlign × Bool), IR.fieldsAlign fs = Spec.maxAlign (fs.map (·.1))
  | [] => rfl
  | (f, _) :: fs => by
      simp only [IR.fieldsAlign, List.map, Spec.maxAlign, IR.fieldsAlign_eq_maxAlign fs]

theorem IR.natural_structOf_eq_prose (fs : List (SizeAlign × Bool)) :
    IR.structOf IR.natural fs = Spec.proseStruct (fs.map (·.1)) := by
  have h := IR.natural_fieldOffsets_eq_prose fs 0 false 0
  simp only [IR.structOf, Spec.proseStruct, h.1, h.2, IR.fieldsAlign_eq_maxAlign]
  rfl

/-- The front-end default rules compute the struct layout the spec's prose
describes, provided no field has size zero. The front end leaves zero-sized
fields out of the layout; the spec and the IR rules do not. -/
theorem FrontEnd.default_addFields_eq_prose :
    ∀ (fs : List SizeAlign) (s : SizeAlign), 1 ≤ s.align → (∀ f ∈ fs, f.size ≠ 0) →
      (FrontEnd.addFields FrontEnd.default s fs).1 = Spec.proseOffsets s.size fs ∧
      (FrontEnd.addFields FrontEnd.default s fs).2.size = Spec.proseEnd s.size fs ∧
      (FrontEnd.addFields FrontEnd.default s fs).2.align = max s.align (Spec.maxAlign fs)
  | [], s, hs, _ => by
      simp [FrontEnd.addFields, Spec.proseOffsets, Spec.proseEnd, Spec.maxAlign]; omega
  | f :: fs, s, hs, h => by
      have hf : (f.size == 0) = false := by
        simpa using h f (List.mem_cons_self ..)
      have hrest : ∀ g ∈ fs, g.size ≠ 0 := fun g hg => h g (List.mem_cons_of_mem _ hg)
      have ih := FrontEnd.default_addFields_eq_prose fs
        ⟨alignUp s.size f.align + f.size, max s.align f.align⟩
        (Nat.le_trans hs (Nat.le_max_left ..)) hrest
      simp only [FrontEnd.addFields, hf, FrontEnd.default, FrontEnd.defaultAddField,
        Spec.proseOffsets, Spec.proseEnd, Spec.maxAlign]
      simp only [FrontEnd.default] at ih
      refine ⟨by simp [ih.1], by simp [ih.2.1], ?_⟩
      simp [ih.2.2, Nat.max_assoc]

theorem FrontEnd.default_structOf_eq_prose (fs : List SizeAlign) (h : ∀ f ∈ fs, f.size ≠ 0) :
    FrontEnd.structOf FrontEnd.default fs = Spec.proseStruct fs := by
  have ih := FrontEnd.default_addFields_eq_prose fs ⟨0, 1⟩ (Nat.le_refl 1) h
  have h1 := Spec.one_le_maxAlign fs
  have hb : FrontEnd.default.beginStruct = ⟨0, 1⟩ := rfl
  have he : ∀ s, FrontEnd.default.endStruct s = s := fun _ => rfl
  simp only [FrontEnd.structOf, Spec.proseStruct, hb, he]
  cases hadd : FrontEnd.addFields FrontEnd.default ⟨0, 1⟩ fs with
  | mk offs total =>
    cases total
    simp_all

end Slang.Layout

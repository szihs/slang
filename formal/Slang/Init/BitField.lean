/-
Bit fields in structs: where each field `T f : n` goes, how it is read and written.

Sources. No document describes bit fields: the language spec (specification/) has no
section on them and the user guide mentions them only as compiler options
(docs/user-guide/08-compiling.md:1167-1168, docs/command-line-slangc-reference.md:471-481,
"-bitfield-packing-rules"). The packing rules below therefore come from the compiler:

* include/slang.h:1042-1050, `BitfieldPackingRules::Default` = "Uses LSB-first packing;
  fields may share storage across underlying type sizes."
* source/slang/semantic-checking/slang-check-decl.cpp:22580-22772 (`visitAggTypeDecl`,
  default rules): adjacent bit fields form a group; an ordinary data member or a
  non-bit-field property ends the group; a zero-width field ends the group and then joins
  the next one; a field starts a new group when `total + n > max(width of T, backing)`;
  the backing integer of a group is unsigned and as wide as the widest declared type in
  the group (8, 16, 32 or 64 bits); fields get offsets LSB-first in declaration order.
* source/slang/ir-passes/slang-ir-bit-field-accessors.cpp: the getter shifts the backing
  word left then right (arithmetic for a signed field type), so a read is the n bits at
  the field's offset, sign-extended when `T` is signed; the setter masks the value to
  n bits and replaces exactly those bits of the backing word.

Model: a backing word is a `BitVec W`; a field is an offset and a width.
-/

namespace Slang.Init.BitField

/-- An integer type: its width in bits and whether it is signed. -/
structure IntTy where
  bits : Nat
  signed : Bool
deriving Repr, BEq, DecidableEq, Inhabited

/-- A data member of a struct: a bit field `T f : n` or an ordinary member `T f`. -/
inductive Member where
  | bit (ty : IntTy) (width : Nat)
  | plain (ty : IntTy)
deriving Repr, Inhabited

/-! ## Packing (default rules) -/

/-- One backing integer: its width and the (member index, field width) pairs placed in it,
in declaration order. -/
structure Group where
  backing : Nat
  fields : List (Nat × Nat)
deriving Repr, Inhabited

/-- The packing state of `visitAggTypeDecl`: current backing width, bits used, current group
and the groups already finished. -/
structure St where
  bw : Nat := 0
  tw : Nat := 0
  cur : List (Nat × Nat) := []
  done : List Group := []
deriving Repr, Inhabited

/-- `finishBitfieldGroup` (slang-check-decl.cpp:22606): emit the current group, if any. -/
def finish (s : St) : St :=
  match s.cur with
  | [] => { s with bw := 0, tw := 0 }
  | _ => { bw := 0, tw := 0, cur := [], done := s.done ++ [⟨s.bw, s.cur⟩] }

/-- One member (slang-check-decl.cpp:22706-22768). A field wider than its type is diagnosed
(E: BitFieldTooWide) and skipped; the generator never produces one. -/
def step (s : St) (i : Nat) : Member → St
  | .plain _ => finish s
  | .bit ty w =>
    if ty.bits < w then s
    else
      let s1 := if w = 0 then finish s else s
      let s2 := if max ty.bits s1.bw < s1.tw + w then finish s1 else s1
      { s2 with bw := max ty.bits s2.bw, tw := s2.tw + w, cur := s2.cur ++ [(i, w)] }

def packFrom (s : St) (i : Nat) : List Member → St
  | [] => s
  | m :: ms => packFrom (step s i m) (i + 1) ms

/-- All groups of a struct's members. -/
def pack (ms : List Member) : List Group := (finish (packFrom {} 0 ms)).done

/-- Offsets of consecutive widths starting at `s`: `(offset, width)` pairs. -/
def places : List Nat → Nat → List (Nat × Nat)
  | [], _ => []
  | w :: ws, s => (s, w) :: places ws (s + w)

def sumW : List Nat → Nat
  | [] => 0
  | w :: ws => w + sumW ws

/-- Where a bit field lives: the index of its backing word, its offset and width. -/
structure Place where
  unit : Nat
  offset : Nat
  width : Nat
deriving Repr, Inhabited

/-- The placement of member `idx`, if it is a bit field in some group. -/
def placeOf (gs : List Group) (idx : Nat) : Option Place := Id.run do
  let mut u := 0
  for g in gs do
    let ps := places (g.fields.map (·.2)) 0
    for (f, p) in g.fields.zip ps do
      if f.1 = idx then return some ⟨u, p.1, p.2⟩
    u := u + 1
  return none

/-! ## Reading and writing a field of a backing word -/

/-- Ones exactly at bits `off .. off + w - 1` (for `w ≤ W`). -/
def fieldMask (W off w : Nat) : BitVec W := (BitVec.allOnes W >>> (W - w)) <<< off

/-- The setter: replace bits `off .. off + w - 1` of `b` by `v`. -/
def write {W w : Nat} (b : BitVec W) (off : Nat) (v : BitVec w) : BitVec W :=
  (b &&& ~~~(fieldMask W off w)) ||| ((v.setWidth W <<< off) &&& fieldMask W off w)

/-- The getter before the sign: the `w` bits at `off`. -/
def read {W : Nat} (b : BitVec W) (off w : Nat) : BitVec w := b.extractLsb' off w

/-- A read as a number of the field's type: sign-extended when the type is signed. -/
def readVal {W : Nat} (signed : Bool) (b : BitVec W) (off w : Nat) : Int :=
  if signed then (read b off w).toInt else (read b off w).toNat

/-- A value of the field's type reduced to `w` bits, read back with the field's sign. -/
def reduce (signed : Bool) (w : Nat) (x : Int) : Int :=
  if signed then (BitVec.ofInt w x).toInt else (BitVec.ofInt w x).toNat

theorem fieldMask_bit {W off w i : Nat} (h : w ≤ W) :
    (fieldMask W off w).getLsbD i = (decide (i < W) && decide (off ≤ i) && decide (i < off + w)) := by
  unfold fieldMask
  rw [BitVec.getLsbD_shiftLeft, BitVec.getLsbD_ushiftRight, BitVec.getLsbD_allOnes]
  by_cases h1 : i < W <;> by_cases h2 : i < off <;> by_cases h3 : i < off + w <;>
    simp [h1, h2, h3] <;> omega

/-- A read after a write gives the written bits. -/
theorem read_write {W w : Nat} (b : BitVec W) (off : Nat) (v : BitVec w) (h : off + w ≤ W) :
    read (write b off v) off w = v := by
  apply BitVec.eq_of_getLsbD_eq
  intro j hj
  unfold read write
  have hw : w ≤ W := by omega
  simp only [BitVec.getLsbD_extractLsb', BitVec.getLsbD_or, BitVec.getLsbD_and, BitVec.getLsbD_not,
    fieldMask_bit hw, BitVec.getLsbD_shiftLeft, BitVec.getLsbD_setWidth]
  have e1 : off + j - off = j := by omega
  rw [e1]
  have a1 : off + j < W := by omega
  have a2 : ¬ off + j < off := by omega
  have a3 : off ≤ off + j := by omega
  have a4 : off + j < off + w := by omega
  have a5 : j < W := by omega
  simp [hj, a1, a2, a3, a4, a5]

/-- A read after a write, as numbers: the written value reduced to `w` bits (sign-extended for a
signed field). -/
theorem readVal_write {W : Nat} (signed : Bool) (b : BitVec W) (off w : Nat) (x : Int)
    (h : off + w ≤ W) :
    readVal signed (write b off (BitVec.ofInt w x)) off w = reduce signed w x := by
  unfold readVal reduce
  rw [read_write b off _ h]

/-- The signed reading of the reduced value is `x` taken modulo `2^w` into `[-2^(w-1), 2^(w-1))`. -/
theorem reduce_signed (w : Nat) (x : Int) : reduce true w x = x.bmod (2 ^ w) := by
  simp [reduce, BitVec.toInt_ofInt]

/-- A write leaves every field that does not overlap the written one unchanged. -/
theorem read_write_other {W w w2 : Nat} (b : BitVec W) (off off2 : Nat) (v : BitVec w)
    (h : off + w ≤ W) (hd : off + w ≤ off2 ∨ off2 + w2 ≤ off) :
    read (write b off v) off2 w2 = read b off2 w2 := by
  apply BitVec.eq_of_getLsbD_eq
  intro j hj
  unfold read write
  have hw : w ≤ W := by omega
  simp only [BitVec.getLsbD_extractLsb', BitVec.getLsbD_or, BitVec.getLsbD_and, BitVec.getLsbD_not,
    fieldMask_bit hw, BitVec.getLsbD_shiftLeft, BitVec.getLsbD_setWidth]
  have out : ¬ (off ≤ off2 + j ∧ off2 + j < off + w) := by omega
  by_cases h1 : off2 + j < W
  · by_cases h2 : off ≤ off2 + j
    · have h3 : ¬ off2 + j < off + w := by omega
      simp [hj, h1, h2, h3]
    · have h2' : off2 + j < off := by omega
      simp [hj, h1, h2, h2']
  · have : b.getLsbD (off2 + j) = false := BitVec.getLsbD_of_ge b _ (by omega)
    simp [hj, h1, this]

/-! ## Fields do not overlap -/

theorem places_bounds : ∀ (ws : List Nat) (s : Nat) (p : Nat × Nat),
    p ∈ places ws s → s ≤ p.1 ∧ p.1 + p.2 ≤ s + sumW ws
  | [], _, _, h => by simp [places] at h
  | w :: ws, s, p, h => by
    simp only [places, List.mem_cons] at h
    rcases h with h | h
    · subst h; simp [sumW]
    · have := places_bounds ws (s + w) p h
      simp [sumW]; omega

/-- Fields of one group, placed LSB-first, are pairwise disjoint and in declaration order:
each field ends at or before the next one starts. -/
theorem places_disjoint : ∀ (ws : List Nat) (s : Nat),
    List.Pairwise (fun a b => a.1 + a.2 ≤ b.1) (places ws s)
  | [], _ => List.Pairwise.nil
  | w :: ws, s => by
    simp only [places]
    refine List.Pairwise.cons ?_ (places_disjoint ws (s + w))
    intro p hp
    exact (places_bounds ws (s + w) p hp).1

/-- The invariant of the packing state: the current group uses at most its backing width and
every finished group fits in its backing integer. -/
def Inv (s : St) : Prop :=
  sumW (s.cur.map (·.2)) = s.tw ∧ s.tw ≤ s.bw ∧ ∀ g ∈ s.done, sumW (g.fields.map (·.2)) ≤ g.backing

theorem sumW_append (a b : List Nat) : sumW (a ++ b) = sumW a + sumW b := by
  induction a with
  | nil => simp [sumW]
  | cons x xs ih => simp [sumW, ih]; omega

theorem finish_inv (s : St) (h : Inv s) : Inv (finish s) ∧ (finish s).tw = 0 ∧ (finish s).bw = 0 := by
  unfold finish
  split
  · refine ⟨⟨?_, ?_, ?_⟩, rfl, rfl⟩
    · rename_i hc; simp [hc, sumW]
    · simp
    · exact h.2.2
  · rcases h with ⟨h1, h2, h3⟩
    refine ⟨⟨by simp [sumW], by simp, ?_⟩, rfl, rfl⟩
    intro g hg
    simp only [List.mem_append, List.mem_singleton] at hg
    rcases hg with hg | hg
    · exact h3 g hg
    · subst hg; simp only; omega

theorem step_inv (s : St) (i : Nat) (m : Member) (h : Inv s) : Inv (step s i m) := by
  cases m with
  | plain ty => exact (finish_inv s h).1
  | bit ty w =>
    unfold step
    by_cases hw : ty.bits < w
    · simp [hw]; exact h
    · simp only [hw, ite_false]
      have h1 : Inv (if w = 0 then finish s else s) := by
        split
        · exact (finish_inv s h).1
        · exact h
      generalize hs1 : (if w = 0 then finish s else s) = s1 at h1
      by_cases hf : max ty.bits s1.bw < s1.tw + w
      · simp only [hf, ite_true]
        have ⟨⟨a1, a2, a3⟩, t0, b0⟩ := finish_inv s1 h1
        refine ⟨?_, ?_, a3⟩
        · simp [List.map_append, sumW_append, a1, sumW]
        · simp only [t0, b0]; omega
      · simp only [hf, ite_false]
        rcases h1 with ⟨a1, a2, a3⟩
        refine ⟨?_, ?_, a3⟩
        · simp [List.map_append, sumW_append, a1, sumW]
        · show s1.tw + w ≤ max ty.bits s1.bw
          omega

theorem packFrom_inv : ∀ (ms : List Member) (s : St) (i : Nat), Inv s → Inv (packFrom s i ms)
  | [], _, _, h => h
  | m :: ms, s, i, h => packFrom_inv ms (step s i m) (i + 1) (step_inv s i m h)

/-- Every backing integer holds its fields: the widths of a group sum to at most its width. -/
theorem pack_fits (ms : List Member) : ∀ g ∈ pack ms, sumW (g.fields.map (·.2)) ≤ g.backing := by
  have h0 : Inv ({} : St) := ⟨by simp [sumW], by simp, by simp⟩
  exact (finish_inv _ (packFrom_inv ms {} 0 h0)).1.2.2

/-- Fields do not overlap and stay inside their backing integer: in every group, the placed
fields are pairwise disjoint and each ends at or below the backing width. -/
theorem pack_no_overlap (ms : List Member) :
    ∀ g ∈ pack ms,
      List.Pairwise (fun a b => a.1 + a.2 ≤ b.1) (places (g.fields.map (·.2)) 0) ∧
      ∀ p ∈ places (g.fields.map (·.2)) 0, p.1 + p.2 ≤ g.backing := by
  intro g hg
  refine ⟨places_disjoint _ 0, ?_⟩
  intro p hp
  have := places_bounds _ 0 p hp
  have := pack_fits ms g hg
  omega

/-! ## The compiler's getter computes the model's read -/

/-- The signed getter (slang-ir-bit-field-accessors.cpp:73-86): shift the backing word left so the
field's top bit is the word's top bit, then shift right arithmetically, all at the backing width
`W`. The result is the field's bits sign-extended to `W`. -/
theorem getter_eq_read_signed {W : Nat} (b : BitVec W) (off w : Nat) (h : off + w ≤ W) (hw : 0 < w) :
    (b <<< (W - (off + w))).sshiftRight (W - w) = (read b off w).signExtend W := by
  apply BitVec.eq_of_getLsbD_eq
  intro i hi
  unfold Slang.Init.BitField.read
  rw [BitVec.getLsbD_sshiftRight, BitVec.getLsbD_signExtend]
  simp only [BitVec.msb_eq_getLsbD_last, BitVec.getLsbD_shiftLeft, BitVec.getLsbD_extractLsb']
  by_cases h1 : W - w + i < W
  · have : i < w := by omega
    simp [h1, hi, this]
    have e : W - w + i - (W - (off + w)) = off + i := by omega
    have n : ¬ (W - w + i < W - (off + w)) := by omega
    simp [n, e]
    intro _; exact hi
  · have : ¬ i < w := by omega
    simp [h1, hi, this]
    have a : W - 1 < W := by omega
    have n : ¬ (W - 1 < W - (off + w)) := by omega
    have e : W - 1 - (W - (off + w)) = off + (w - 1) := by omega
    have c : w - 1 < w := by omega
    simp [a, n, e, c]
    intro _; exact hi

/-- The unsigned getter: the same shifts with a logical right shift give the field's bits
zero-extended to `W`. -/
theorem getter_eq_read_unsigned {W : Nat} (b : BitVec W) (off w : Nat) (h : off + w ≤ W) :
    (b <<< (W - (off + w))) >>> (W - w) = (read b off w).setWidth W := by
  apply BitVec.eq_of_getLsbD_eq
  intro i hi
  unfold Slang.Init.BitField.read
  rw [BitVec.getLsbD_ushiftRight, BitVec.getLsbD_setWidth]
  simp only [BitVec.getLsbD_shiftLeft, BitVec.getLsbD_extractLsb']
  by_cases h1 : W - w + i < W
  · have : i < w := by omega
    have e : W - w + i - (W - (off + w)) = off + i := by omega
    have n : ¬ (W - w + i < W - (off + w)) := by omega
    simp [h1, hi, this, n, e]
  · have : ¬ i < w := by omega
    simp [h1, hi, this]

/-- The same shifts done after C's integer promotion to 32 bits do not compute the read. For a
16-bit backing word holding 5 in a 3-bit signed field at offset 0, the C++ and Metal text
`int16_t(x) << 13 >> 13` is evaluated in `int` and gives 5; the read is -3. -/
theorem c_promotion_counterexample :
    (((5 : BitVec 16).signExtend 32) <<< 13).sshiftRight 13 = 5#32 ∧
      (read (5 : BitVec 16) 0 3).toInt = -3 := by decide

/-! ## Executable simulation of a struct value -/

/-- A struct value: backing words (as natural numbers with their widths) and plain members. -/
structure Val where
  words : Array (Nat × Nat)   -- (width, bits)
  plains : Array Int

def roundUnit (w : Nat) : Nat := if w ≤ 8 then 8 else if w ≤ 16 then 16 else if w ≤ 32 then 32 else 64

/-- Read member `idx` of a value, given the layout. -/
def getField (ms : List Member) (gs : List Group) (v : Val) (idx : Nat) : Int :=
  match ms[idx]?, placeOf gs idx with
  | some (.bit ty _), some p =>
    let (W, bits) := v.words[p.unit]!
    readVal ty.signed (BitVec.ofNat W bits) p.offset p.width
  | _, _ => v.plains[idx]!

/-- Convert an integer to a type (the C conversion: modulo `2^bits`). -/
def toTy (ty : IntTy) (x : Int) : Int := reduce ty.signed ty.bits x

/-- Write member `idx`: first the conversion of `x` to the member's type, then the setter. -/
def setField (ms : List Member) (gs : List Group) (v : Val) (idx : Nat) (x : Int) : Val :=
  match ms[idx]?, placeOf gs idx with
  | some (.bit ty _), some p =>
    let (W, bits) := v.words[p.unit]!
    let x' := toTy ty x
    let nb := write (BitVec.ofNat W bits) p.offset (BitVec.ofInt p.width x')
    { v with words := v.words.set! p.unit (W, nb.toNat) }
  | some (.plain ty), _ => { v with plains := v.plains.set! idx (toTy ty x) }
  | _, _ => v

/-- A zero value (`S s = {}`: the backing words are zero-initialized, slang-check-decl.cpp:22616). -/
def zeroVal (ms : List Member) (gs : List Group) : Val :=
  { words := (gs.map fun g => (roundUnit g.backing, 0)).toArray,
    plains := (List.replicate ms.length 0).toArray }

/-- `sizeof` of a struct of 32-bit-or-narrower scalars and backing words, natural layout
(each member aligned to its own size; size not rounded to the alignment, as `sizeof` in
slang-test programs shows: see Slang/Layout for the full rules). Members appear in
declaration order with each backing word at the position of its group's first field. -/
def sizeOf (ms : List Member) (gs : List Group) : Nat := Id.run do
  let mut off := 0
  let mut seen : List Nat := []
  let mut i := 0
  for m in ms do
    match m with
    | .plain ty =>
      let a := ty.bits / 8
      off := (off + a - 1) / a * a + a
    | .bit _ _ =>
      match placeOf gs i with
      | some p =>
        if !(seen.contains p.unit) then
          seen := p.unit :: seen
          let a := roundUnit (gs[p.unit]!.backing) / 8
          off := (off + a - 1) / a * a + a
      | none => pure ()
    i := i + 1
  return off

end Slang.Init.BitField

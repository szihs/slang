/-
Smaller facts about the folding code:

1. The 128-bit helper of `MathIntOps` (`addI128`, `subI128`) is 128-bit modular arithmetic.
2. The integer rewrites of `tryOptimizeArithmeticInst` (`slang-ir-peephole.cpp:234-362`) are
   sound against the reference, for each of the eight integer types.
3. The bytecode VM (`slang-vm-inst-impl.cpp`) computes the reference value wherever the
   reference defines one, for division, remainder and shifts (the operations with special
   code in the VM).
-/
import Slang.Fold.Wide

namespace Slang.Fold

set_option maxHeartbeats 0
set_option linter.unusedSimpArgs false

/-! ## 1. `Int128` -/

theorem addI128_spec (a b : I128) :
    (addI128 a b).hi ++ (addI128 a b).lo = (a.hi ++ a.lo) + (b.hi ++ b.lo) := by
  simp only [addI128]; bv_decide_long

theorem subI128_spec (a b : I128) :
    (subI128 a b).hi ++ (subI128 a b).lo = (a.hi ++ a.lo) - (b.hi ++ b.lo) := by
  simp only [subI128]; bv_decide_long

/-! ## 2. Peephole rewrites on integers

Each theorem says: wherever the reference defines the original expression, its value is the
value of the replacement. `X = lit t x` is any literal of type `t`; the rewrites match any
operand, so the operand stands for a run-time value of the type. -/

theorem peep_add_zero (t : MType) (ht : t ∈ intTypes) (x : BitVec 64) :
    refBin .add t t (lit t x) (lit t 0) = some (lit t x) ∧
      refBin .add t t (lit t 0) (lit t x) = some (lit t x) := by
  int_type_cases ht <;> simp [refBin] <;> fold_simp <;> bv_decide_long

theorem peep_sub_zero (t : MType) (ht : t ∈ intTypes) (x : BitVec 64) :
    refBin .sub t t (lit t x) (lit t 0) = some (lit t x) := by
  int_type_cases ht <;> simp [refBin] <;> fold_simp <;> bv_decide_long

/-- `x - x → defaultConstruct` (`slang-ir-peephole.cpp:287-293`), i.e. 0. -/
theorem peep_sub_self (t : MType) (ht : t ∈ intTypes) (x : BitVec 64) :
    refBin .sub t t (lit t x) (lit t x) = some (lit t 0) := by
  int_type_cases ht <;> simp [refBin] <;> fold_simp <;> bv_decide_long

theorem peep_mul_one (t : MType) (ht : t ∈ intTypes) (x : BitVec 64) :
    refBin .mul t t (lit t x) (lit t 1) = some (lit t x) ∧
      refBin .mul t t (lit t 1) (lit t x) = some (lit t x) := by
  int_type_cases ht <;> simp [refBin] <;> fold_simp <;> bv_decide_long

/-- `x * 0 → 0` and `0 * x → 0`, applied to integers unconditionally (`:305-312`). -/
theorem peep_mul_zero (t : MType) (ht : t ∈ intTypes) (x : BitVec 64) :
    refBin .mul t t (lit t x) (lit t 0) = some (lit t 0) ∧
      refBin .mul t t (lit t 0) (lit t x) = some (lit t 0) := by
  int_type_cases ht <;> simp [refBin] <;> fold_simp <;> bv_decide_long

theorem peep_div_one (t : MType) (ht : t ∈ intTypes) (x : BitVec 64) :
    refBin .div t t (lit t x) (lit t 1) = some (lit t x) := by
  int_type_cases ht <;> simp [refBin] <;> fold_simp <;> bv_decide_long

/-- `0 / x → 0` (`:316-319`): where `0 / x` is defined (`x ≠ 0`), it is 0. Where `x = 0` the
reference allows any result, so the rewrite is sound. -/
theorem peep_div_zero (t : MType) (ht : t ∈ intTypes) (y : BitVec 64)
    (hd : refBinDef .div t t (lit t 0) (lit t y)) :
    refBinVal .div t t (lit t 0) (lit t y) = lit t 0 := by
  revert hd
  int_type_cases ht <;> fold_simp <;> bv_decide_long

/-- `&&` / `||` with a literal operand (`:325-362`) on `bool` operands. -/
theorem peep_logic (x : BitVec 64) :
    refBin .land .bool .bool (lit .bool x) (lit .bool 0) = some (lit .bool 0) ∧
    refBin .land .bool .bool (lit .bool 0) (lit .bool x) = some (lit .bool 0) ∧
    refBin .land .bool .bool (lit .bool x) (lit .bool 1) = some (lit .bool x) ∧
    refBin .land .bool .bool (lit .bool 1) (lit .bool x) = some (lit .bool x) ∧
    refBin .lor .bool .bool (lit .bool x) (lit .bool 0) = some (lit .bool x) ∧
    refBin .lor .bool .bool (lit .bool 0) (lit .bool x) = some (lit .bool x) ∧
    refBin .lor .bool .bool (lit .bool x) (lit .bool 1) = some (lit .bool 1) ∧
    refBin .lor .bool .bool (lit .bool 1) (lit .bool x) = some (lit .bool 1) := by
  simp [refBin] <;> fold_simp <;> bv_decide_long

/-! ## 3. The VM -/

theorem vm_div_eq_ref (t : MType) (ht : t ∈ intTypes) (x y : BitVec 64)
    (hd : refBinDef .div t t (lit t x) (lit t y)) :
    ext t (VM.div t.signed ((lit t x).setWidth t.width) ((lit t y).setWidth t.width)) =
      refBinVal .div t t (lit t x) (lit t y) := by
  revert hd
  int_type_cases ht <;> fold_simp <;> bv_decide_long

theorem vm_rem_eq_ref (t : MType) (ht : t ∈ intTypes) (x y : BitVec 64)
    (hd : refBinDef .rem t t (lit t x) (lit t y)) :
    ext t (VM.rem t.signed ((lit t x).setWidth t.width) ((lit t y).setWidth t.width)) =
      refBinVal .rem t t (lit t x) (lit t y) := by
  revert hd
  int_type_cases ht <;> fold_simp <;> bv_decide_long

theorem vm_shl_eq_ref (t ct : MType) (ht : t ∈ intTypes) (hct : ct ∈ intTypes) (x y : BitVec 64)
    (hd : refBinDef .shl t ct (lit t x) (lit ct y)) :
    ext t (VM.shl ct.signed ((lit t x).setWidth t.width) ((lit ct y).setWidth ct.width)) =
      refBinVal .shl t ct (lit t x) (lit ct y) := by
  revert hd
  int_type_cases ht <;> int_type_cases hct <;> fold_simp <;> bv_decide_long

theorem vm_shr_eq_ref (t ct : MType) (ht : t ∈ intTypes) (hct : ct ∈ intTypes) (x y : BitVec 64)
    (hd : refBinDef .shr t ct (lit t x) (lit ct y)) :
    ext t (VM.shr t.signed ct.signed ((lit t x).setWidth t.width) ((lit ct y).setWidth ct.width)) =
      refBinVal .shr t ct (lit t x) (lit ct y) := by
  revert hd
  int_type_cases ht <;> int_type_cases hct <;> fold_simp <;> bv_decide_long

/-! ## 4. Counterexamples for the VM's cast to `bool` -/

/-- `bool(uint(2))`: the reference gives 1, the VM stores 2 (slangi prints 2). -/
theorem vm_castToBool_not_normalized :
    (VM.castToBool false (2 : BitVec 32)).setWidth 64 ≠ refCast .u32 .bool 2 := by decide

/-- `bool(uint64_t(2^32))`: the reference gives 1 (true), the VM stores 0 (false), so an `if`
on it takes the wrong branch (reproduced on slangi). -/
theorem vm_castToBool_drops_high_bits :
    VM.castToBool false (0x100000000 : BitVec 64) = 0 ∧ refCast .u64 .bool 0x100000000 = 1 := by
  decide

end Slang.Fold

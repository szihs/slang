/-
SCCP's integer folding against the reference (`Slang/Fold/Ref.lean`).

For each of the eight integer types and every folded operator: SCCP folds exactly where the
reference defines a result, and the literal it stores is the reference value in canonical
form. The operands are arbitrary literals of the type (`lit t x` for any 64-bit `x`).
-/
import Slang.Fold.Wide

namespace Slang.Fold

set_option maxHeartbeats 0
set_option linter.unusedSimpArgs false

theorem sccp_folds_iff_defined (op : BinOp) (t : MType) (ht : t ∈ intTypes) (x y : BitVec 64) :
    sccpBinFolds op t t (lit t x) (lit t y) = refBinDef op t t (lit t x) (lit t y) := by
  int_type_cases ht <;> cases op <;> fold_simp <;> bv_decide_long

theorem sccp_val_eq_ref (op : BinOp) (t : MType) (ht : t ∈ intTypes) (x y : BitVec 64)
    (hd : refBinDef op t t (lit t x) (lit t y)) :
    sccpBinVal op t t (lit t x) (lit t y) = refBinVal op t t (lit t x) (lit t y) := by
  revert hd
  int_type_cases ht <;> cases op <;> fold_simp <;> bv_decide_long

/-- **SCCP = reference** for binary integer operations on two literals of one integer type:
`some r` exactly where the reference defines `r`; `none` (left unfolded) exactly where the
reference leaves the result undefined or target-defined. -/
theorem sccpBin_eq_refBin (op : BinOp) (t : MType) (ht : t ∈ intTypes) (x y : BitVec 64) :
    sccpBin op t t (lit t x) (lit t y) = refBin op t t (lit t x) (lit t y) := by
  unfold sccpBin refBin
  rw [sccp_folds_iff_defined op t ht]
  split
  · rename_i h; rw [sccp_val_eq_ref op t ht x y h]
  · rfl

/-- Shifts whose count has a different integer type: the same agreement. -/
theorem sccp_shift_folds_iff_defined (op : BinOp) (hop : op = .shl ∨ op = .shr)
    (t ct : MType) (ht : t ∈ intTypes) (hct : ct ∈ intTypes) (x y : BitVec 64) :
    sccpBinFolds op t ct (lit t x) (lit ct y) = refBinDef op t ct (lit t x) (lit ct y) := by
  rcases hop with rfl | rfl <;> int_type_cases ht <;> int_type_cases hct <;> fold_simp <;>
    bv_decide_long

theorem sccp_shift_val_eq_ref (op : BinOp) (hop : op = .shl ∨ op = .shr)
    (t ct : MType) (ht : t ∈ intTypes) (hct : ct ∈ intTypes) (x y : BitVec 64)
    (hd : refBinDef op t ct (lit t x) (lit ct y)) :
    sccpBinVal op t ct (lit t x) (lit ct y) = refBinVal op t ct (lit t x) (lit ct y) := by
  revert hd
  rcases hop with rfl | rfl <;> int_type_cases ht <;> int_type_cases hct <;> fold_simp <;>
    bv_decide_long

/-- Unary `-`, `~` and `!`: SCCP always folds, to the reference value. -/
theorem sccp_un_eq_ref (op : UnOp) (t : MType) (ht : t ∈ intTypes) (x : BitVec 64) :
    sccpUnFolds op t (lit t x) = true ∧
      sccpUnVal op t (lit t x) = refUnVal op t (lit t x) := by
  int_type_cases ht <;> cases op <;> fold_simp <;> bv_decide_long

/-- Integer and bool casts: SCCP's `evalCast` (through `IRBuilder::getIntValue`) and the front
end's `TypeCastIntVal` both give the reference conversion. -/
theorem cast_eq_ref (s d : MType) (hs : s ∈ castTypes) (hd : d ∈ castTypes) (x : BitVec 64) :
    sccpCast d (lit s x) = refCast s d (lit s x) ∧ frontCast d (lit s x) = refCast s d (lit s x) := by
  cast_type_cases hs <;> cast_type_cases hd <;> fold_simp <;> bv_decide_long

end Slang.Fold

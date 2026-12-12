/-
The front end's integer folding (`BuiltinOperationIntVal::tryFoldImpl`) against the reference.
Together with `Slang/Fold/SccpThm.lean` this shows the front end and SCCP agree on every
binary and unary integer operation over the eight integer types.
-/
import Slang.Fold.Wide

namespace Slang.Fold

set_option maxHeartbeats 0
set_option linter.unusedSimpArgs false

theorem front_folds_iff_defined (op : BinOp) (t : MType) (ht : t ∈ intTypes) (x y : BitVec 64) :
    frontBinFolds op t t (lit t x) (lit t y) = refBinDef op t t (lit t x) (lit t y) := by
  int_type_cases ht <;> cases op <;> fold_simp <;> bv_decide_long

theorem front_val_eq_ref (op : BinOp) (t : MType) (ht : t ∈ intTypes) (x y : BitVec 64)
    (hd : refBinDef op t t (lit t x) (lit t y)) :
    frontBinVal op t t (lit t x) (lit t y) = refBinVal op t t (lit t x) (lit t y) := by
  revert hd
  int_type_cases ht <;> cases op <;> fold_simp <;> bv_decide_long

theorem front_shift_folds_iff_defined (op : BinOp) (hop : op = .shl ∨ op = .shr)
    (t ct : MType) (ht : t ∈ intTypes) (hct : ct ∈ intTypes) (x y : BitVec 64) :
    frontBinFolds op t ct (lit t x) (lit ct y) = refBinDef op t ct (lit t x) (lit ct y) := by
  rcases hop with h | h <;> subst h <;> int_type_cases ht <;> int_type_cases hct <;>
    fold_simp <;> bv_decide_long

theorem front_shift_val_eq_ref (op : BinOp) (hop : op = .shl ∨ op = .shr)
    (t ct : MType) (ht : t ∈ intTypes) (hct : ct ∈ intTypes) (x y : BitVec 64)
    (hd : refBinDef op t ct (lit t x) (lit ct y)) :
    frontBinVal op t ct (lit t x) (lit ct y) = refBinVal op t ct (lit t x) (lit ct y) := by
  revert hd
  rcases hop with h | h <;> subst h <;> int_type_cases ht <;> int_type_cases hct <;>
    fold_simp <;> bv_decide_long

/-- **Front end = reference** for binary integer operations on two constants of one integer
type: a constant exactly where the reference defines the result, and that constant is the
reference value. -/
theorem frontBin_eq_refBin (op : BinOp) (t : MType) (ht : t ∈ intTypes) (x y : BitVec 64) :
    (if frontBinFolds op t t (lit t x) (lit t y) then
        some (frontBinVal op t t (lit t x) (lit t y)) else none) =
      refBin op t t (lit t x) (lit t y) := by
  unfold refBin
  rw [front_folds_iff_defined op t ht]
  split
  · rename_i h; rw [front_val_eq_ref op t ht x y h]
  · rfl

theorem front_un_eq_ref (op : UnOp) (t : MType) (ht : t ∈ intTypes) (x : BitVec 64) :
    frontUnFolds op t (lit t x) = true ∧
      frontUnVal op t (lit t x) = refUnVal op t (lit t x) := by
  int_type_cases ht <;> cases op <;> fold_simp <;> bv_decide_long

end Slang.Fold

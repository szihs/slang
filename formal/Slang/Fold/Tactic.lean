/-
Tactics shared by the folding theorems: split a membership in `intTypes` into the eight
concrete types, and unfold the models down to `BitVec` terms for `bv_decide`.
-/
import Slang.Fold.Ref

namespace Slang.Fold

/-- Integer types plus `bool`, the domain of the cast theorems. -/
def castTypes : List MType := .bool :: intTypes

macro "int_type_cases " h:ident : tactic =>
  `(tactic| (simp only [intTypes, List.mem_cons, List.not_mem_nil, or_false] at $h:ident;
             rcases $h:ident with e | e | e | e | e | e | e | e <;> subst e))

macro "cast_type_cases " h:ident : tactic =>
  `(tactic| (simp only [castTypes, intTypes, List.mem_cons, List.not_mem_nil, or_false] at $h:ident;
             rcases $h:ident with e | e | e | e | e | e | e | e | e <;> subst e))

/-- Unfold every model and reference definition, including `normalize`. -/
macro "fold_simp_raw" : tactic =>
  `(tactic| simp [sccpBinFolds, sccpBinVal, frontBinFolds, frontBinVal, sccpUnFolds, sccpUnVal,
      frontUnFolds, frontUnVal, refBinVal, refBinDef, refUnVal, refCast, sccpCast, frontCast,
      applyBin, applyUn, BinOp.resultType, BinOp.isCompare, BinOp.isDivRem, UnOp.resultType,
      Ops.add, Ops.sub, Ops.mul, Ops.div, Ops.rem, Ops.neg, Ops.lsh, Ops.rsh,
      Ops.bitAnd, Ops.bitOr, Ops.bitXor, Ops.bitNot, Ops.logicalNot,
      Ops.compEql, Ops.compNeq, Ops.compLess, Ops.compLeq, Ops.compGreater, Ops.compGeq,
      Ops.logicalAnd, Ops.logicalOr, Ops.divQ, Ops.divOv, Ops.remR, Ops.mag,
      ordLt, ordGt, ordEq, boolRes, mkRes, MVal.mk', MVal.isNeg, normalize, irIntLit, lit, ext,
      b2w, inRange, cmpLt, cmpGt, addI128, subI128, negI128, extS, extU, extV, minFor, maxFor,
      VM.div, VM.rem, VM.shl, VM.shr, VM.maskCount, refBin, bne,
      MType.i8, MType.i16, MType.i32, MType.i64, MType.u8, MType.u16, MType.u32, MType.u64,
      MType.bool, beq_iff_eq, -BitVec.shiftLeft_eq', -BitVec.ushiftRight_eq', -BitVec.sshiftRight_eq'])

end Slang.Fold

/-
Lemmas that move a division or remainder on `w`-bit values to 64 bits, so that `bv_decide` can
compare the reference (on `w` bits) with the model (which divides 64-bit words). Proved for
every `w ≤ 64` from the core `BitVec` lemmas `toNat_udiv`, `toNat_umod`, `toInt_sdiv`,
`toInt_srem`.

Also the normalization of a stored word, as truncation followed by extension, for each width;
and `srem` as one unsigned remainder of magnitudes, the shape in which `MathIntOps::rem`
computes it.
-/
import Slang.Fold.Tactic

namespace Slang.Fold

private theorem lt64 {w : Nat} (h : w ≤ 64) (a : BitVec w) : a.toNat < 2 ^ 64 :=
  Nat.lt_of_lt_of_le a.isLt (Nat.pow_le_pow_right (by decide) h)

theorem udiv_wide {w : Nat} (h : w ≤ 64) (a b : BitVec w) :
    a / b = ((a.setWidth 64) / (b.setWidth 64)).setWidth w := by
  apply BitVec.eq_of_toNat_eq
  simp only [BitVec.toNat_udiv, BitVec.toNat_setWidth, Nat.mod_eq_of_lt (lt64 h a), Nat.mod_eq_of_lt (lt64 h b)]
  rw [Nat.mod_eq_of_lt (Nat.lt_of_le_of_lt (Nat.div_le_self _ _) a.isLt)]

theorem umod_wide {w : Nat} (h : w ≤ 64) (a b : BitVec w) :
    a % b = ((a.setWidth 64) % (b.setWidth 64)).setWidth w := by
  apply BitVec.eq_of_toNat_eq
  simp only [BitVec.toNat_umod, BitVec.toNat_setWidth, Nat.mod_eq_of_lt (lt64 h a), Nat.mod_eq_of_lt (lt64 h b)]
  rw [Nat.mod_eq_of_lt (Nat.lt_of_le_of_lt (Nat.mod_le _ _) a.isLt)]

theorem dvd64 {w : Nat} (h : w ≤ 64) : 2 ^ w ∣ 2 ^ 64 := Nat.pow_dvd_pow 2 h

/-- Truncating a 64-bit word to `w` bits: its signed value modulo `2^w`. -/
theorem toInt_setWidth_of_64 {w : Nat} (h : w ≤ 64) (X : BitVec 64) :
    (X.setWidth w).toInt = X.toInt.bmod (2 ^ w) := by
  rw [BitVec.toInt_setWidth, BitVec.toInt_eq_toNat_bmod X, Int.bmod_bmod_of_dvd (dvd64 h)]

theorem sdiv_wide {w : Nat} (h : w ≤ 64) (a b : BitVec w) :
    a.sdiv b = ((a.signExtend 64).sdiv (b.signExtend 64)).setWidth w := by
  apply BitVec.eq_of_toInt_eq
  rw [toInt_setWidth_of_64 h, BitVec.toInt_sdiv, BitVec.toInt_sdiv,
      BitVec.toInt_signExtend_of_le h, BitVec.toInt_signExtend_of_le h,
      Int.bmod_bmod_of_dvd (dvd64 h)]

theorem srem_wide {w : Nat} (h : w ≤ 64) (a b : BitVec w) :
    a.srem b = ((a.signExtend 64).srem (b.signExtend 64)).setWidth w := by
  apply BitVec.eq_of_toInt_eq
  rw [toInt_setWidth_of_64 h, BitVec.toInt_srem (a.signExtend 64),
      BitVec.toInt_signExtend_of_le h, BitVec.toInt_signExtend_of_le h,
      ← BitVec.toInt_srem, BitVec.toInt_bmod_cancel]

/-- `srem` takes the remainder of the magnitudes and gives it the sign of the dividend. -/
theorem srem_mag {w : Nat} (a b : BitVec w) :
    a.srem b = (if a.msb then -((if a.msb then -a else a) % (if b.msb then -b else b))
                else (if a.msb then -a else a) % (if b.msb then -b else b)) := by
  unfold BitVec.srem
  cases ha : a.msb <;> cases hb : b.msb <;> simp

/-! ### Per-width normalization lemmas (`bv_decide`) -/

theorem trunc_sext8 (a : BitVec 8) : (a.signExtend 64).setWidth 8 = a := by bv_decide_long
theorem trunc_sext16 (a : BitVec 16) : (a.signExtend 64).setWidth 16 = a := by bv_decide_long
theorem trunc_sext32 (a : BitVec 32) : (a.signExtend 64).setWidth 32 = a := by bv_decide_long

theorem normalize_eq (t : MType) (ht : t ∈ intTypes) (r : BitVec 64) :
    normalize t r = ext t (r.setWidth t.width) := by
  int_type_cases ht <;> simp [normalize, ext, MType.i8, MType.i16, MType.i32, MType.i64,
    MType.u8, MType.u16, MType.u32, MType.u64] <;> bv_decide_long

theorem normalize_s8 (r : BitVec 64) : normalize ⟨8, true⟩ r = (r.setWidth 8).signExtend 64 := by
  simp [normalize]; bv_decide_long
theorem normalize_s16 (r : BitVec 64) : normalize ⟨16, true⟩ r = (r.setWidth 16).signExtend 64 := by
  simp [normalize]; bv_decide_long
theorem normalize_s32 (r : BitVec 64) : normalize ⟨32, true⟩ r = (r.setWidth 32).signExtend 64 := by
  simp [normalize]; bv_decide_long
theorem normalize_s64 (r : BitVec 64) : normalize ⟨64, true⟩ r = r := by simp [normalize]
theorem normalize_u8 (r : BitVec 64) : normalize ⟨8, false⟩ r = (r.setWidth 8).setWidth 64 := by
  simp [normalize]; bv_decide_long
theorem normalize_u16 (r : BitVec 64) : normalize ⟨16, false⟩ r = (r.setWidth 16).setWidth 64 := by
  simp [normalize]; bv_decide_long
theorem normalize_u32 (r : BitVec 64) : normalize ⟨32, false⟩ r = (r.setWidth 32).setWidth 64 := by
  simp [normalize]; bv_decide_long
theorem normalize_u64 (r : BitVec 64) : normalize ⟨64, false⟩ r = r := by simp [normalize]
theorem normalize_bool (r : BitVec 64) : normalize ⟨1, false⟩ r = (r.setWidth 1).setWidth 64 := by
  simp [normalize]; bv_decide_long

/-- Unfold the models and the reference down to `BitVec` terms for `bv_decide`. Normalization
is rewritten as truncation and extension; the reference's `w`-bit division and remainder are
moved to 64 bits (`sdiv_wide` and the others), and `srem` is a remainder of magnitudes
(`srem_mag`), which is the shape in which `MathIntOps` computes them. Without these rewrites the
SAT solver has to show a 64-bit divider equal to a 16- or 32-bit one, and times out. -/
macro "fold_simp" : tactic =>
  `(tactic| simp [sccpBinFolds, sccpBinVal, frontBinFolds, frontBinVal, sccpUnFolds, sccpUnVal,
      frontUnFolds, frontUnVal, refBinVal, refBinDef, refBin, refUnVal, refCast, sccpCast,
      frontCast, applyBin, applyUn, BinOp.resultType, BinOp.isCompare, BinOp.isDivRem,
      UnOp.resultType,
      Ops.add, Ops.sub, Ops.mul, Ops.div, Ops.rem, Ops.neg, Ops.lsh, Ops.rsh,
      Ops.bitAnd, Ops.bitOr, Ops.bitXor, Ops.bitNot, Ops.logicalNot,
      Ops.compEql, Ops.compNeq, Ops.compLess, Ops.compLeq, Ops.compGreater, Ops.compGeq,
      Ops.logicalAnd, Ops.logicalOr, Ops.divQ, Ops.divOv, Ops.remR, Ops.mag,
      ordLt, ordGt, ordEq, boolRes, mkRes, MVal.mk', MVal.isNeg, irIntLit, lit, ext,
      b2w, inRange, cmpLt, cmpGt, addI128, subI128, negI128, extS, extU, extV, minFor, maxFor,
      VM.div, VM.rem, VM.shl, VM.shr, VM.maskCount, bne, beq_iff_eq,
      -BitVec.shiftLeft_eq', -BitVec.ushiftRight_eq', -BitVec.sshiftRight_eq',
      normalize_s8, normalize_s16, normalize_s32, normalize_s64,
      normalize_u8, normalize_u16, normalize_u32, normalize_u64, normalize_bool,
      trunc_sext8, trunc_sext16, trunc_sext32,
      sdiv_wide (w := 8) (by decide), sdiv_wide (w := 16) (by decide), sdiv_wide (w := 32) (by decide),
      srem_wide (w := 8) (by decide), srem_wide (w := 16) (by decide), srem_wide (w := 32) (by decide),
      udiv_wide (w := 8) (by decide), udiv_wide (w := 16) (by decide), udiv_wide (w := 32) (by decide),
      umod_wide (w := 8) (by decide), umod_wide (w := 16) (by decide), umod_wide (w := 32) (by decide),
      srem_mag (w := 64)])

end Slang.Fold

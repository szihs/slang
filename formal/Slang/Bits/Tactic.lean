/-
The proof tactic for the per-input equalities in `Slang.Bits.Ops`: unfold every
model to `BitVec` operations on fixed widths, push branches inside `Out.ok`, then
hand the goal to `bv_decide`.
-/
import Slang.Bits.Targets
import Slang.BvDecide

namespace Slang.Bits

set_option linter.unusedSimpArgs false

/-- Unfold all bit-operation models and decide the fixed-width goal with `bv_decide`. -/
macro "bits_solve" : tactic => `(tactic| (
  intros
  simp (config := {decide := true}) only [
    countbitsGlsl, countbitsSpirv, countbitsMetal, countbitsCpu, countbitsCuda, countbitsWgsl,
    emulatedCountbits64,
    firstbithighCpu, firstbithighCuda, firstbithighGlsl, firstbithighSpirv, firstbithighMetal,
    firstbithighWgsl, cpuU32Firstbithigh, cpuU64Firstbithigh,
    firstbitlowCpu, firstbitlowCuda, firstbitlowGlsl, firstbitlowSpirv, firstbitlowMetal,
    firstbitlowWgsl, cpuU32Firstbitlow, cpuU64Firstbitlow,
    reversebitsCpu, reversebitsCuda, reversebitsGlsl, reversebitsSpirv, reversebitsMetal,
    reversebitsWgsl, cpuU32Reversebits, cpuU64Reversebits,
    refCountbits, refFirstbithigh, refFirstbitlow, refReversebits,
    popc, hiBit, loBit, revAux, lz, tz, intCast, lo32, hi32, pack64,
    findUMsb, findSMsb, findILsb, opBitCount, opBitReverse,
    glslFindMSB, glslFindLSB, glslBitCount, glslBitfieldReverse,
    metalClz, metalCtz, metalPopcount, metalReverseBits,
    wgslCountOneBits, wgslFirstLeadingBit, wgslFirstTrailingBit, wgslReverseBits,
    builtinClz, builtinCtz, cudaClz, cudaFfs, cudaPopc, cudaBrev,
    Out.ite_ok, Out.ok.injEq,
    true_and, and_true, false_and, and_false, true_or, or_true, false_or, or_false,
    ite_true, ite_false, BitVec.signExtend_eq, BitVec.setWidth_eq,
    refBitfieldExtract, refBitfieldInsert, clikeExtractU, clikeExtractS, clikeInsert,
    opBitFieldExtract, opBitFieldInsert, spirvNarrowExtractAs32, spirvNarrowInsertAs32,
    glslModuleBitfieldReverseDefault]
  <;> bv_decide_long))

end Slang.Bits

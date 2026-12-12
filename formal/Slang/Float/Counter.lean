import Slang.Float.IEEE
import Slang.Float.Sccp

/-
Concrete counterexamples, each checked by `decide` on the bit-pattern model, for the
floating-point rewrites that do not preserve IEEE 754 results, and for the folds whose result
differs from what the same operation gives at run time.
-/
namespace Slang.Float.Counter

open Slang.Float

-- binary32 bit patterns
def pz : Nat := 0x00000000
def nz : Nat := 0x80000000
def one32 : Nat := 0x3F800000
def negOne : Nat := 0xBF800000
def half32 : Nat := 0x3F000000
def three : Nat := 0x40400000
def five : Nat := 0x40A00000
def inf32 : Nat := 0x7F800000
def nan32 : Nat := 0x7FC00000
def minSub32 : Nat := 0x00000001

/-! ## Peephole rewrites (slang-ir-peephole.cpp:268-325) -/

/-- `x + 0.0 → x` (:272-279, `isZero` matches `+0.0`): wrong at `x = -0`, where the sum is `+0`.
(Already known; restated here on the model.) -/
theorem add_posZero : add single nz pz = pz ∧ pz ≠ nz := by decide

/-- `x - (-0.0) → x` (:283-286, `isZero` also matches `-0.0`): wrong at `x = -0`. (Known.) -/
theorem sub_negZero : sub single nz nz = pz := by decide

/-- `x - x → 0` (:287-293): wrong at infinities and NaN. (Known.) -/
theorem sub_self : isNaN single (sub single inf32 inf32) = true ∧
    isNaN single (sub single nan32 nan32) = true := by decide

/-- `0 * x → 0` and `x * 0 → 0` (:305-312, only when `allowUnsafeOptimizations`): wrong for
negative `x` (the product is `-0`) and for infinite or NaN `x`. -/
theorem mul_zero : mul single pz negOne = nz ∧ isNaN single (mul single pz inf32) = true ∧
    isNaN single (mul single pz nan32) = true := by decide

/-- `0 / x → 0` (:316-319, only when `allowUnsafeOptimizations`): wrong for `x = 0`, NaN, and
negative `x`. -/
theorem div_zero : isNaN single (div single pz pz) = true ∧ div single pz negOne = nz ∧
    isNaN single (div single pz nan32) = true := by decide

/-! ## WGSL legalization of `matrix / scalar` (slang-ir-legalize-binary-operator.cpp:101-116)

`replaceMatrixDividedByScalarWithMul` rewrites `m / s` to `m * (1.0 / s)`, under every
`-fp-mode`. The quotient and the product of the reciprocal differ. -/

theorem div_vs_mul_recip :
    div single five three = 0x3FD55555 ∧ mul single five (div single one32 three) = 0x3FD55556 := by
  decide

/-- With a subnormal divisor the reciprocal overflows: `minSub / minSub = 1`, but
`minSub * (1 / minSub) = minSub * inf = inf`. -/
theorem div_vs_mul_recip_overflow :
    div single minSub32 minSub32 = one32 ∧ div single one32 minSub32 = inf32 ∧
    mul single minSub32 (div single one32 minSub32) = inf32 := by decide

/-! ## SCCP: a comparison of a float literal with an integer literal (slang-ir-sccp.cpp:937-981) -/

/-- `feq(1.0f, 1)` folds to false: the integer literal's `floatVal` is the double with bits `1`
(the smallest subnormal), not `1.0`. Unfolded, the comparison converts `1` to `1.0f`: true. -/
theorem sccp_mixed_eq :
    sccpMixedCmp single eq one32 1 = false ∧ runtimeMixedCmp single eq one32 1 = true := by decide

/-- `flt(0.5f, 1)` folds to false (0.5 < 4.9e-324 is false); unfolded it is true. -/
theorem sccp_mixed_lt :
    sccpMixedCmp single lt half32 1 = false ∧ runtimeMixedCmp single lt half32 1 = true := by decide

/-! ## C++ and CUDA emission of a `float` NaN constant (slang-emit-cpp.cpp:1104-1110)

The constant is printed as `(0.0 / 0.0)`, a `double` expression. In `x + (0.0 / 0.0)` with a
`float` `x`, C++ computes in `double`, and `slang_bit_cast<uint32_t>` of that `double` reads its
low 32 bits. The model: the binary64 sum is a NaN whose low 32 bits are 0, while the binary32
sum the program asks for is a NaN. -/

theorem cpp_nan_literal_double :
    add double (cvt single double one32) (qNaN double) % 2 ^ 32 = 0 ∧
    isNaN single (add single one32 (qNaN single)) = true ∧ isNaN single 0 = false := by decide

/-! ## SCCP's folds agree with IEEE on the special values (spot checks, not a proof for all
inputs; the harness and `Theorems` cover the rest) -/

theorem sccp_spot_single :
    sccpBin single add nz pz = add single nz pz ∧
    sccpBin single sub inf32 inf32 = sub single inf32 inf32 ∧
    sccpBin single div pz pz = div single pz pz ∧
    sccpBin single mul minSub32 half32 = mul single minSub32 half32 ∧
    sccpBin single div five three = div single five three := by decide

/-- binary16 folds go through binary64 and then binary32 (`getFloatValue`); for these
operands, which produce a tie at binary16 precision (`1 + 2^-11`) and an underflow, the result
is still correctly rounded. -/
theorem sccp_spot_half :
    sccpBin half add 0x3C00 0x1000 = add half 0x3C00 0x1000 ∧
    sccpBin half mul 0x0001 0x3800 = mul half 0x0001 0x3800 ∧
    sccpBin half div 0x3C00 0x4200 = div half 0x3C00 0x4200 := by decide

end Slang.Float.Counter

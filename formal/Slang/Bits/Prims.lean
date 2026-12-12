/-
Target primitives the core-module bodies are built from, each modelled from its
own specification (quoted in the doc comment), not from what Slang does with it.

`Out α` records whether the emitted program is accepted (`ok v`) or rejected by
the target's compiler or validator (`rejected`). Undefined behaviour of the C
builtins is modelled separately, as an arbitrary value (see `builtinClz`).
-/
import Slang.Bits.Ref

namespace Slang.Bits

/-- Outcome of compiling and running a target's code on one input: a value, or a
program that the target's compiler or validator rejects. -/
inductive Out (α : Type) where
  | ok (v : α)
  | rejected (why : String)
  deriving DecidableEq, Repr

namespace Out
/-- The program is rejected for every input of this type. -/
def isRejected : Out α → Bool
  | rejected _ => true
  | ok _ => false
/-- Pushes a branch between two defined results inside `ok`. -/
theorem ite_ok {c : Prop} [Decidable c] (a b : α) :
    (if c then ok a else ok b) = ok (if c then a else b) := by
  split <;> rfl
end Out

/-! ## Slang integer conversion -/

/-- `__intCast<U>(x)` and `U(x)` between integer types: sign-extend a signed source,
zero-extend an unsigned one, truncate when narrowing (C conversion rules).
Observed: `countbits(int8_t(-1))` gives 32 on the CPU target, and the SPIR-V emitted for `__intCast<uint32_t>(int16_t)` is
`OpSConvert %uint` (sign extension). -/
def intCast (sg : Sign) (x : BitVec w) (v : Nat) : BitVec v :=
  match sg with
  | .s => x.signExtend v
  | .u => x.setWidth v

/-- Low and high 32-bit halves of a 64-bit value: `bit_cast<uint2>(v)` and
`__asuint2(v)` give `.x` = low, `.y` = high (the emitted SPIR-V builds the pair as
`OpUConvert v`, `OpUConvert (v >> 32)`). -/
def lo32 (x : BitVec 64) : BitVec 32 := x.extractLsb' 0 32
def hi32 (x : BitVec 64) : BitVec 32 := x.extractLsb' 32 32
/-- `__asuint64(uint2(lo, hi))`. -/
def pack64 (lo hi : BitVec 32) : BitVec 64 := hi ++ lo

/-! ## GLSL.std.450 and SPIR-V core (32-bit only under Vulkan) -/

/-- GLSL.std.450 `FindUMsb`: "Results in the bit number of the most-significant 1-bit
in the binary representation of Value. If Value is 0, the result has all bits set
... This instruction is currently limited to 32-bit width components." -/
def findUMsb (x : BitVec 32) : BitVec 32 := hiBit x 32

/-- GLSL.std.450 `FindSMsb`: "For positive numbers, the result is the bit number of
the most significant 1-bit. For negative numbers, the result is the bit number of
the most significant 0-bit. For a Value of 0 or -1, the result has all bits set." -/
def findSMsb (x : BitVec 32) : BitVec 32 := if x.msb then hiBit (~~~x) 32 else hiBit x 32

/-- GLSL.std.450 `FindILsb`: "Results in the bit number of the least-significant 1-bit
in the binary representation of Value. If Value is 0, the result has all bits set." -/
def findILsb (x : BitVec 32) : BitVec 32 := loBit x 0 32

/-- SPIR-V `OpBitCount`: "The result is the unsigned value that is the number of bits
in Base that are 1." -/
def opBitCount (x : BitVec w) : BitVec 32 := popc x w

/-- SPIR-V `OpBitReverse`: "The bit-number n of the result is taken from bit-number
Width - 1 - n of Base." -/
def opBitReverse (x : BitVec w) : BitVec w := revAux x w

/-! ## GLSL 4.60 §8.8 (widths extended by GL_EXT_shader_explicit_arithmetic_types) -/

/-- GLSL `findMSB`: "For positive integers, the result will be the bit number of the
most significant one bit. For negative integers, the result will be the bit number
of the most significant zero bit. For a value of zero or negative one, -1 will be
returned." The return is a signed integer of the operand's width (genIType with
the same bits per component), here sign-extended to 32 bits as Slang's `uint`
result would see it for widths ≤ 32. -/
def glslFindMSB (sg : Sign) (x : BitVec w) : BitVec 32 :=
  if sg = .s ∧ x.msb then hiBit (~~~x) w else hiBit x w

/-- GLSL `findLSB`: "Returns the bit number of the least significant one bit ... If
value is zero, -1 will be returned." -/
def glslFindLSB (x : BitVec w) : BitVec 32 := loBit x 0 w

/-- GLSL `bitCount`: "Returns the number of one bits in the binary representation of
value." -/
def glslBitCount (x : BitVec w) : BitVec 32 := popc x w

/-- GLSL `bitfieldReverse`: "The bit numbered n of the result will be taken from bit
(bits - 1) - n of value." -/
def glslBitfieldReverse (x : BitVec w) : BitVec w := revAux x w

/-! ## Metal Shading Language 4.1, §6.4 "Integer functions" -/

/-- Leading zeros below position `i`, scanning down from bit `i-1`. -/
def lz (x : BitVec w) : Nat → BitVec 32
  | 0 => 0#32
  | i + 1 => if x.getLsbD i then 0#32 else 1#32 + lz x i

/-- Trailing zeros from bit `i`, scanning up at most `k` bits. -/
def tz (x : BitVec w) (i : Nat) : Nat → BitVec 32
  | 0 => 0#32
  | k + 1 => if x.getLsbD i then 0#32 else 1#32 + tz x (i + 1) k

/-- MSL `clz`: "Returns the number of leading 0-bits in x, starting at the most
significant bit position. If x is 0, returns the size in bits of the type of x".
(Value as a 32-bit number; it is at most 64.) -/
def metalClz (x : BitVec w) : BitVec 32 := lz x w

/-- MSL `ctz`: "Returns the count of trailing 0-bits in x. If x is 0, returns the size
in bits of the type of x". -/
def metalCtz (x : BitVec w) : BitVec 32 := tz x 0 w

/-- MSL `popcount`: "Returns the number of nonzero bits in x." -/
def metalPopcount (x : BitVec w) : BitVec 32 := popc x w

/-- MSL `reverse_bits`: "Returns the reversal of the bits of x." -/
def metalReverseBits (x : BitVec w) : BitVec w := revAux x w

/-! ## WGSL (W3C CR), §17.5 "Numeric built-in functions"; i32/u32 only -/

/-- `countOneBits`: "The number of 1 bits in the representation of e." -/
def wgslCountOneBits (x : BitVec 32) : BitVec 32 := popc x 32

/-- `firstLeadingBit` (signed): "-1 if e is 0 or -1. Otherwise the position of the
most significant bit in e that is different from e's sign bit."
`firstLeadingBit` (unsigned): "T(-1) if e is zero. Otherwise the position of the
most significant 1 bit in e." -/
def wgslFirstLeadingBit (sg : Sign) (x : BitVec 32) : BitVec 32 :=
  match sg with
  | .s => if x.msb then hiBit (~~~x) 32 else hiBit x 32
  | .u => hiBit x 32

/-- `firstTrailingBit`: "T(-1) if e is zero. Otherwise the position of the least
significant 1 bit in e." -/
def wgslFirstTrailingBit (x : BitVec 32) : BitVec 32 := loBit x 0 32

/-- `reverseBits`: "Reverses the bits in e: The bit at position k of the result equals
the bit at position 31 - k of e." -/
def wgslReverseBits (x : BitVec 32) : BitVec 32 := revAux x 32

/-! ## C/C++ (GCC/Clang builtins), used by the CPU prelude when `SLANG_GCC_FAMILY` -/

/-- `__builtin_clz(unsigned int x)`: "Returns the number of leading 0-bits in x,
starting at the most significant bit position. If x is 0, the result is undefined."
(GCC manual, "Bit Operation Builtins".) The parameter is `unsigned int` (32 bits), so a
`uint64_t` argument is converted to it, i.e. truncated.

Undefined behaviour is modelled as an arbitrary result `junk` that every theorem
quantifies over (`∀ junk`), so a property proved for all `junk` does not depend on
what the compiler does with `clz(0)`; a result that changes with `junk` shows the
undefined case is reached. (C undefined behaviour licenses more than an arbitrary
value; this model is the weakest form that still exposes the dependence.) -/
def builtinClz (junk : BitVec 32) (x : BitVec 32) : BitVec 32 :=
  if x = 0#32 then junk else lz x 32

/-- `__builtin_ctz(unsigned int x)`: "Returns the number of trailing 0-bits in x,
starting at the least significant bit position. If x is 0, the result is undefined."
Same treatment of the undefined case as `builtinClz`. -/
def builtinCtz (junk : BitVec 32) (x : BitVec 32) : BitVec 32 :=
  if x = 0#32 then junk else tz x 0 32

/-! ## CUDA math API (integer intrinsics) -/

/-- `__clz(x)`: "Return the number of consecutive high-order zero bits in a 32-bit
integer. Count the number of consecutive leading zero bits, starting at the most
significant bit (bit 31) of x." `__clzll`: the same "in a 64-bit integer". -/
def cudaClz (x : BitVec w) : BitVec 32 := lz x w

/-- `__ffs(x)` / `__ffsll(x)`: "Find the position of the first (least significant) bit
set to 1 in x, where the least significant bit position is 1. ... __ffs(0) returns 0." -/
def cudaFfs (x : BitVec w) : BitVec 32 := if x = 0#w then 0#32 else tz x 0 w + 1#32

/-- `__popc` / `__popcll`: "Count the number of bits that are set to 1 in a 32-bit
(64-bit) integer." -/
def cudaPopc (x : BitVec w) : BitVec 32 := popc x w

/-- `__brev` / `__brevll`: "Reverse the bit order of a 32-bit (64-bit) unsigned integer." -/
def cudaBrev (x : BitVec w) : BitVec w := revAux x w

end Slang.Bits

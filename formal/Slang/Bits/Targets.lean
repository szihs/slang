/-
Transcriptions of the core-module bodies of the integer bit operations, one
definition per target `__target_switch` case, on top of the primitives in
`Slang.Bits.Prims`. Each doc comment cites the source lines it transcribes. The
transcription follows what the code does, including where it looks wrong.

Width dispatch (`T is int8_t || ...`) becomes `if w = 8 ...`; the signedness of
`T` is the `Sign` argument. A case whose emitted program the target's compiler
or validator rejects is `.rejected`, with the observed message; see the report
for the command that produced it.

Scalar overloads only. The vector overloads were checked by compiling (report,
section "vector overloads"), not modelled.
-/
import Slang.Bits.Prims

namespace Slang.Bits

/-! ## countbits — hlsl.meta.slang:10240-10329 -/

/-- `__emulatedCountbits64` (hlsl.meta.slang:10244-10249) on top of a 32-bit count:
`countbits(bit_cast<uint2>(v))`, then `.x + .y`. -/
def emulatedCountbits64 (count32 : BitVec 32 → BitVec 32) (v : BitVec 64) : BitVec 32 :=
  count32 (lo32 v) + count32 (hi32 v)

/-- GLSL case, hlsl.meta.slang:10276-10290, after the 8-bit preamble at 10263-10268
(`if (T is int8_t || T is uint8_t) return countbits(__intCast<uint32_t>(value));`). -/
def countbitsGlsl (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 then .ok (glslBitCount (intCast sg x 32))
  else if w = 64 then .ok (emulatedCountbits64 glslBitCount (intCast sg x 64))
  else if w = 16 then .ok (glslBitCount (intCast sg x 32))
  else .ok (glslBitCount x)

/-- SPIR-V case, hlsl.meta.slang:10296-10310 (same shape as GLSL, `OpBitCount`). -/
def countbitsSpirv (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 then .ok (opBitCount (intCast sg x 32))
  else if w = 64 then .ok (emulatedCountbits64 opBitCount (intCast sg x 64))
  else if w = 16 then .ok (opBitCount (intCast sg x 32))
  else .ok (opBitCount x)

/-- Metal case, hlsl.meta.slang:10291-10292: `($TR)popcount($0)`, after the 8-bit
preamble. -/
def countbitsMetal (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 then .ok (metalPopcount (intCast sg x 32))
  else .ok (metalPopcount x)

/-- CPU case, hlsl.meta.slang:10293-10295 `$P_countbits($0)`: `U16_countbits(v)` /
`I16_countbits(v) = U16_countbits(uint16_t(v))` (prelude/slang-cpp-scalar-intrinsics.h:
986-1024), `U32_/I32_countbits` (1103-1118, 1205-1208), `U64_/I64_countbits`
(1243-1258, 1330-1333): a count of the `w`-bit pattern. The 8-bit preamble runs first,
so `I8_countbits` (1054) is never reached. -/
def countbitsCpu (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 then .ok (popc (intCast sg x 32) 32)
  else .ok (popc x w)

/-- CUDA case: same call shape, prelude/slang-cuda-prelude.h:2609-2665, 2713-2716,
2773-2776, 2812-2815, 2852-2855 (`__popc`, `__popcll`). -/
def countbitsCuda (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 then .ok (cudaPopc (intCast sg x 32))
  else .ok (cudaPopc x)

/-- WGSL case, hlsl.meta.slang:10311-10320: `int32_t` goes through
`countbits(__intCast<uint32_t>(value))`; everything else is `countOneBits` as is. -/
def countbitsWgsl (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 then .rejected "E99997 internal error: 8 bit integer type emitted"
  else if w = 16 then .rejected "E56103: 16-bit integers not supported in WGSL"
  else if w = 64 then .rejected "emits countOneBits on i64/u64; WGSL has no 64-bit integers"
  else .ok (wgslCountOneBits (intCast sg x 32))

/-! ## firstbithigh — hlsl.meta.slang:11899-11984 -/

/-- CPU (`SLANG_GCC_FAMILY && !SLANG_LLVM`) `U32_firstbithigh`,
prelude/slang-cpp-scalar-intrinsics.h:1141-1160: `0 → ~0u`, else `31 - __builtin_clz(v)`. -/
def cpuU32Firstbithigh (junk : BitVec 32) (v : BitVec 32) : BitVec 32 :=
  if v = 0#32 then none32 else 31#32 - builtinClz junk v

/-- CPU `U64_firstbithigh`, prelude/slang-cpp-scalar-intrinsics.h:1281-1301:
`0 → ~0`, else `63 - __builtin_clz(v)`. `__builtin_clz` takes `unsigned int`, so the
`uint64_t` argument is truncated to its low 32 bits. -/
def cpuU64Firstbithigh (junk : BitVec 32) (v : BitVec 64) : BitVec 32 :=
  if v = 0#64 then none32 else 63#32 - builtinClz junk (v.setWidth 32)

/-- CPU case, hlsl.meta.slang:11915 `$P_firstbithigh($0)`. `I32_firstbithigh` /
`I64_firstbithigh` (1215-1220, 1340-1345) complement negative inputs first. No
`I8_/U8_/I16_/U16_firstbithigh` exists in the prelude. -/
def firstbithighCpu (junk : BitVec 32) (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 ∨ w = 16 then .rejected "use of undeclared identifier 'I8_firstbithigh' (etc.)"
  else
    let v := if sg = .s ∧ x.msb then ~~~x else x
    if w = 64 then .ok (cpuU64Firstbithigh junk (v.setWidth 64))
    else .ok (cpuU32Firstbithigh junk (v.setWidth 32))

/-- CUDA case, hlsl.meta.slang:11916; prelude/slang-cuda-prelude.h:2725-2731
(`31 - __clz(v)`), 2783-2789, 2824-2829 (`63 - __clzll(v)`), and the I64 wrapper. -/
def firstbithighCuda (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 ∨ w = 16 then .rejected "no I8_/U8_/I16_/U16_firstbithigh in the CUDA prelude"
  else
    let v := if sg = .s ∧ x.msb then ~~~x else x
    if v = 0#w then .ok none32 else .ok (BitVec.ofNat 32 (w - 1) - cudaClz v)

/-- GLSL case, hlsl.meta.slang:11917-11918: `findMSB` on the operand as is. For a
64-bit operand `findMSB` returns `int64_t`, which GLSL does not convert implicitly to
the `uint` result: glslang rejects the emitted assignment. -/
def firstbithighGlsl (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 64 then .rejected "glslang: cannot convert from 'global int64_t' to 'temp highp uint'"
  else .ok (glslFindMSB sg x)

/-- SPIR-V case, hlsl.meta.slang:11928-11973. -/
def firstbithighSpirv (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 32 then
    .ok (match sg with | .s => findSMsb (x.setWidth 32) | .u => findUMsb (x.setWidth 32))
  else if w = 8 ∨ w = 16 then
    -- `int value32 = __intCast<int>(value)` / `uint value32 = __intCast<uint>(value)`
    .ok (match sg with | .s => findSMsb (intCast .s x 32) | .u => findUMsb (intCast .u x 32))
  else
    -- 64-bit: lines 11957-11972
    let val0 := intCast sg x 64
    let val := if sg = .s ∧ x.msb then ~~~val0 else val0
    let hy := hi32 val
    let hx := lo32 val
    let highestBitHalf := if hy ≠ 0#32 then hy else hx
    let count := findUMsb highestBitHalf
    if count = ~~~0#32 then .ok none32
    else .ok (if hy ≠ 0#32 then count + 32#32 else count)

/-- Metal case, hlsl.meta.slang:11920-11927. -/
def firstbithighMetal (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  let v := if sg = .s ∧ x.msb then ~~~x else x
  if v = 0#w then .ok none32
  else .ok (BitVec.ofNat 32 w - 1#32 - metalClz v)

/-- WGSL case, hlsl.meta.slang:11974: `__intCast<uint>(firstLeadingBit(value))`;
`firstLeadingBit` exists for `i32`/`u32` only. -/
def firstbithighWgsl (sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 32 then .ok (wgslFirstLeadingBit sg (x.setWidth 32))
  else .rejected "WGSL has no 8/16/64-bit integers"

/-! ## firstbitlow — hlsl.meta.slang:12014-12068 -/

/-- CPU `U32_firstbitlow`, prelude/slang-cpp-scalar-intrinsics.h:1120-1139. -/
def cpuU32Firstbitlow (junk : BitVec 32) (v : BitVec 32) : BitVec 32 :=
  if v = 0#32 then none32 else builtinCtz junk v

/-- CPU `U64_firstbitlow`, prelude/slang-cpp-scalar-intrinsics.h:1260-1279:
`0 → ~0`, else `__builtin_ctz(v)`, whose `unsigned int` parameter truncates `v`. -/
def cpuU64Firstbitlow (junk : BitVec 32) (v : BitVec 64) : BitVec 32 :=
  if v = 0#64 then none32 else builtinCtz junk (v.setWidth 32)

/-- CPU case, hlsl.meta.slang:12026; I32/I64 wrappers at 1210-1213, 1335-1338. -/
def firstbitlowCpu (junk : BitVec 32) (_sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 ∨ w = 16 then .rejected "use of undeclared identifier 'I8_firstbitlow' (etc.)"
  else if w = 64 then .ok (cpuU64Firstbitlow junk (x.setWidth 64))
  else .ok (cpuU32Firstbitlow junk (x.setWidth 32))

/-- CUDA case, hlsl.meta.slang:12027; prelude/slang-cuda-prelude.h:2718-2723
(`v == 0 ? ~0u : __ffs(v) - 1`), 2817-2822 (`__ffsll`). -/
def firstbitlowCuda (_sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 8 ∨ w = 16 then .rejected "no I8_/U8_/I16_/U16_firstbitlow in the CUDA prelude"
  else if x = 0#w then .ok none32 else .ok (cudaFfs x - 1#32)

/-- GLSL case, hlsl.meta.slang:12028-12031: `findLSB` as is; rejected by glslang for
64-bit operands as for `findMSB`. -/
def firstbitlowGlsl (_sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 64 then .rejected "glslang: cannot convert from 'global int64_t' to 'temp highp uint'"
  else .ok (glslFindLSB x)

/-- SPIR-V case, hlsl.meta.slang:12034-12064. The 8/16-bit branch computes
`value32` but passes `$value` (the 8/16-bit operand) to `FindILsb`, whose result type
is 32-bit `uint`; spirv-val rejects it ("expected all operands to have the same bit
width as Result Type"). -/
def firstbitlowSpirv (_sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 32 then .ok (findILsb (x.setWidth 32))
  else if w = 8 ∨ w = 16 then
    .rejected "spirv-val: FindILsb: expected all operands to have the same bit width as Result Type"
  else
    let val := intCast .u x 64
    let hx := lo32 val
    let hy := hi32 val
    let lowestBitHalf := if hx ≠ 0#32 then hx else hy
    let count := findILsb lowestBitHalf
    if count = ~~~0#32 then .ok none32
    else .ok (if hx = 0#32 then count + 32#32 else count)

/-- Metal case, hlsl.meta.slang:12033: `(value == T(0)) ? uint(-1) : __intCast<uint>(ctz(value))`. -/
def firstbitlowMetal (_sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if x = 0#w then .ok none32 else .ok (metalCtz x)

/-- WGSL case, hlsl.meta.slang:12065. -/
def firstbitlowWgsl (_sg : Sign) (x : BitVec w) : Out (BitVec 32) :=
  if w = 32 then .ok (wgslFirstTrailingBit (x.setWidth 32))
  else .rejected "WGSL has no 8/16/64-bit integers"

/-! ## reversebits — hlsl.meta.slang:15757-15800 -/

/-- CPU `U32_reversebits`, prelude/slang-cpp-scalar-intrinsics.h:1162-1170, verbatim. -/
def cpuU32Reversebits (v0 : BitVec 32) : BitVec 32 :=
  let v := ((v0 >>> 1) &&& 0x55555555#32) ||| ((v0 &&& 0x55555555#32) <<< 1)
  let v := ((v >>> 2) &&& 0x33333333#32) ||| ((v &&& 0x33333333#32) <<< 2)
  let v := ((v >>> 4) &&& 0x0F0F0F0F#32) ||| ((v &&& 0x0F0F0F0F#32) <<< 4)
  let v := ((v >>> 8) &&& 0x00FF00FF#32) ||| ((v &&& 0x00FF00FF#32) <<< 8)
  (v >>> 16) ||| (v <<< 16)

/-- CPU `U64_reversebits`, prelude/slang-cpp-scalar-intrinsics.h:1303-1312, verbatim. -/
def cpuU64Reversebits (v0 : BitVec 64) : BitVec 64 :=
  let v := ((v0 >>> 1) &&& 0x5555555555555555#64) ||| ((v0 &&& 0x5555555555555555#64) <<< 1)
  let v := ((v >>> 2) &&& 0x3333333333333333#64) ||| ((v &&& 0x3333333333333333#64) <<< 2)
  let v := ((v >>> 4) &&& 0x0F0F0F0F0F0F0F0F#64) ||| ((v &&& 0x0F0F0F0F0F0F0F0F#64) <<< 4)
  let v := ((v >>> 8) &&& 0x00FF00FF00FF00FF#64) ||| ((v &&& 0x00FF00FF00FF00FF#64) <<< 8)
  let v := ((v >>> 16) &&& 0x0000FFFF0000FFFF#64) ||| ((v &&& 0x0000FFFF0000FFFF#64) <<< 16)
  (v >>> 32) ||| (v <<< 32)

/-- CPU case, hlsl.meta.slang:15775-15777 `$P_reversebits($0)`; I32 / I64 wrappers
(1222-1225, 1347-1350) reinterpret the bits. No 8/16-bit functions exist. -/
def reversebitsCpu (_sg : Sign) (x : BitVec w) : Out (BitVec w) :=
  if w = 8 ∨ w = 16 then .rejected "use of undeclared identifier 'I8_reversebits' (etc.)"
  else if w = 64 then .ok ((cpuU64Reversebits (x.setWidth 64)).setWidth w)
  else .ok ((cpuU32Reversebits (x.setWidth 32)).setWidth w)

/-- CUDA case: `__brev` / `__brevll` (prelude/slang-cuda-prelude.h:2733-2736, 2831-2834). -/
def reversebitsCuda (_sg : Sign) (x : BitVec w) : Out (BitVec w) :=
  if w = 8 ∨ w = 16 then .rejected "no I8_/U8_/I16_/U16_reversebits in the CUDA prelude"
  else .ok (cudaBrev x)

/-- GLSL case, hlsl.meta.slang:15770-15774: 64-bit is
`pack64(bitfieldReverse(unpack32($0)).yx)`, others `bitfieldReverse` as is.
`unpack32` puts the low half in `.x` (GL_EXT_shader_explicit_arithmetic_types,
"The first of the vector contains the ... least significant bits"). -/
def reversebitsGlsl (_sg : Sign) (x : BitVec w) : Out (BitVec w) :=
  if w = 64 then
    let v := x.setWidth 64
    .ok ((pack64 (glslBitfieldReverse (hi32 v)) (glslBitfieldReverse (lo32 v))).setWidth w)
  else .ok (glslBitfieldReverse x)

/-- SPIR-V case, hlsl.meta.slang:15780-15796. -/
def reversebitsSpirv (sg : Sign) (x : BitVec w) : Out (BitVec w) :=
  if w = 32 then .ok (opBitReverse x)
  else if w = 8 ∨ w = 16 then
    -- `uint val = __intCast<uint>(value); T(reversed >> (32 - sizeof(T) * 8))`
    let reversed := opBitReverse (intCast sg x 32)
    .ok ((reversed >>> (32 - w)).setWidth w)
  else
    let v := intCast sg x 64
    -- halves.x / halves.y reversed in place, then `__asuint64(halves.yx)`
    .ok ((pack64 (opBitReverse (hi32 v)) (opBitReverse (lo32 v))).setWidth w)

/-- Metal case, hlsl.meta.slang:15778-15779: `reverse_bits`. -/
def reversebitsMetal (_sg : Sign) (x : BitVec w) : Out (BitVec w) := .ok (metalReverseBits x)

/-- WGSL case, hlsl.meta.slang:15797: `reverseBits` (i32/u32 only). -/
def reversebitsWgsl (_sg : Sign) (x : BitVec w) : Out (BitVec w) :=
  if w = 32 then .ok ((wgslReverseBits (x.setWidth 32)).setWidth w)
  else .rejected "WGSL has no 8/16/64-bit integers"

/-- GLSL-named `bitfieldReverse(int)` / `(uint)` default body (CPU, CUDA, HLSL):
source/slang/glsl.meta.slang:1106-1112 and 1149-1155. The masks are hex literals
of type `uint`, so `&` and `>>` happen on `uint` (emitted C++:
`uint32_t(x) & 2863311530U) >> 1`): the shifts are logical. -/
def glslModuleBitfieldReverseDefault (v0 : BitVec 32) : BitVec 32 :=
  let v := ((v0 &&& 0xAAAAAAAA#32) >>> 1) ||| ((v0 &&& 0x55555555#32) <<< 1)
  let v := ((v &&& 0xCCCCCCCC#32) >>> 2) ||| ((v &&& 0x33333333#32) <<< 2)
  let v := ((v &&& 0xF0F0F0F0#32) >>> 4) ||| ((v &&& 0x0F0F0F0F#32) <<< 4)
  let v := ((v &&& 0xFF00FF00#32) >>> 8) ||| ((v &&& 0x00FF00FF#32) <<< 8)
  ((v &&& 0xFFFF0000#32) >>> 16) ||| ((v &&& 0x0000FFFF#32) <<< 16)

/-! ## bitfieldExtract / bitfieldInsert -/

/-- C-like emitter, unsigned `bitfieldExtract` (source/slang/emission/slang-emit-c-like.cpp:
4416-4533): `((val >> off) & ((1 << bts) - 1))`, with HLSL / WGSL-run-time shift
semantics: the amount is reduced modulo the width (DXC emits `and i32 %amt, 31`;
WGSL: "The number of bits to shift is the value of e2, modulo the bit width of e1"). -/
def clikeExtractU (x off bts : BitVec 32) : BitVec 32 :=
  (x >>> (off &&& 31#32)) &&& ((1#32 <<< (bts &&& 31#32)) - 1#32)

/-- C-like emitter, signed `bitfieldExtract` (same lines):
`T(((val >> off) & ((1 << bts) - 1)) << (n - bts)) >> (n - bts)` with `>>` arithmetic on
the signed type, modulo shift amounts as above. -/
def clikeExtractS (x off bts : BitVec 32) : BitVec 32 :=
  let field := (x.sshiftRight' (off &&& 31#32)) &&& ((1#32 <<< (bts &&& 31#32)) - 1#32)
  let k := (32#32 - bts) &&& 31#32
  (field <<< k).sshiftRight' k

/-- C-like emitter, `bitfieldInsert` (slang-emit-c-like.cpp:4535-4650):
`(base & ~(((1 << bts) - 1) << off)) | ((ins & ((1 << bts) - 1)) << off)`, modulo shifts. -/
def clikeInsert (base ins off bts : BitVec 32) : BitVec 32 :=
  let m := (1#32 <<< (bts &&& 31#32)) - 1#32
  (base &&& ~~~(m <<< (off &&& 31#32))) ||| ((ins &&& m) <<< (off &&& 31#32))

/-- In C, C++, CUDA and Metal a shift by at least the operand width is undefined.
The C-like extract shifts by `off` and `bts`, and (signed) by `n - bts`. -/
def clikeExtractHasUB (sg : Sign) (off bts : BitVec 32) : Prop :=
  32#32 ≤ off ∨ 32#32 ≤ bts ∨ (sg = .s ∧ bts = 0#32)

/-- SPIR-V `OpBitFieldUExtract` / `OpBitFieldSExtract` / `OpBitFieldInsert` on 32 bits,
from the SPIR-V spec text ("The bits of Base numbered in [Offset, Offset + Count - 1]
become the bits numbered [0, Count - 1] of the result. The remaining bits of the result
will all be the same as bit Offset + Count - 1 of Base" / "will all be 0"; "Count can be
0, in which case the result is 0"; insert: "Any result bits numbered in [Offset,
Offset + Count - 1] come, in order, from the bits numbered [0, Count - 1] of Insert").
Defined when Offset + Count ≤ 32; this is the reference definition at width 32. -/
def opBitFieldExtract (sg : Sign) (x off cnt : BitVec 32) : BitVec 32 := refBitfieldExtract sg x off cnt
def opBitFieldInsert (base ins off cnt : BitVec 32) : BitVec 32 := refBitfieldInsert base ins off cnt

/-- SPIR-V legalization of 8/16-bit `bitfieldExtract`
(source/slang/ir-passes/slang-ir-spirv-legalize.cpp:1981-2008): the base is cast to
`int`/`uint` (sign- or zero-extension) and the instruction's type is set to that 32-bit
type, with no cast back. The 32-bit result reaches the consumer as is; when the consumer
was a widening cast to 32 bits it is removed as a no-op and the store sees this value. -/
def spirvNarrowExtractAs32 (sg : Sign) (x : BitVec w) (off cnt : BitVec 32) : BitVec 32 :=
  opBitFieldExtract sg (intCast sg x 32) off cnt

/-- Same legalization for `bitfieldInsert`: base and insert are both extended to 32 bits. -/
def spirvNarrowInsertAs32 (sg : Sign) (base ins : BitVec w) (off cnt : BitVec 32) : BitVec 32 :=
  opBitFieldInsert (intCast sg base 32) (intCast sg ins 32) off cnt

end Slang.Bits

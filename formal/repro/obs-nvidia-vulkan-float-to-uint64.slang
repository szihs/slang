// Third-party: NVIDIA Vulkan driver, float32 to uint64_t returns a wrong low word.
// Run:      slang-test tests/<dir>/obs-nvidia-vulkan-float-to-uint64.slang
// Observed: Linux vk (GTX 1650, driver 575.64.03): low word 4294967295 for each float source
//           (uint64_t(1e10f) = 0x2FFFFFFFF); cpu and cuda pass; the double source is correct.
// Emitted:  plain `OpConvertFToU %ulong`. Not Slang's code generation.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

// float -> uint64_t for in-range values >= 2^63 (spec: round toward zero; representable, so defined).
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
// gIn: asfloat bits of 1.8e19, 9.3e18, 1e10, 1.5e19 ; asdouble 1.8e19 (lo, hi)
//TEST_INPUT:ubuffer(data=[1601817817 1593905213 1343554297 1599089333 339255552 1139751323], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<uint> gOut;
void put(int i, uint64_t v) { gOut[2 * i] = uint(v); gOut[2 * i + 1] = uint(v >> 32); }
[numthreads(1, 1, 1)]
void computeMain()
{
    put(0, uint64_t(asfloat(gIn[0])));   // 1.8e19 -> 0xf9ccd90000000000
    put(1, uint64_t(asfloat(gIn[1])));   // 9.3e18 -> 0x81103d0000000000
    put(2, uint64_t(asfloat(gIn[2])));   // 1e10   -> 0x00000002540be400
    put(3, uint64_t(asfloat(gIn[3])));   // 1.5e19 -> 0xd02ab50000000000
    put(4, uint64_t(asdouble(uint(gIn[4]), uint(gIn[5])))); // 1.8e19 double -> 0xf9ccd8a1c5080000
}
// CHECK: type: uint32_t
// CHECK-NEXT: 0
// CHECK-NEXT: 4190951680
// CHECK-NEXT: 0
// CHECK-NEXT: 2165325056
// CHECK-NEXT: 1410065408
// CHECK-NEXT: 2
// CHECK-NEXT: 0
// CHECK-NEXT: 3492459776
// CHECK-NEXT: 3305635840
// CHECK-NEXT: 4190951585

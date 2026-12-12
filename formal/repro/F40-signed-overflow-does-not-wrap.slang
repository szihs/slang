// Signed 32/64-bit overflow does not wrap on CUDA, Metal, MoltenVK and the C++ target.
// Run:      slang-test tests/<dir>/F40-signed-overflow-does-not-wrap.slang
// Expected: 1 -1 1   (spec types-fundamental.md:82)
// Observed: cuda, Metal, Mac vk (MoltenVK): 0 2147483647 0.  Linux vk, llvm, and cpu through
//           slang-test's in-process compiler: 1 -1 1.  The C++ target built with host GCC 13.3 or
//           Clang 14 (F40-signed-overflow-host-exe.slang) also fails.
// Emitted:  `(a_0 + a_0) / int(2)`: signed overflow is undefined in C++, CUDA and MSL.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

// Signed int overflow must wrap (spec types-fundamental.md:82). a = INT_MAX read at run time.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[2147483647], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    int a = gIn[0];
    gOut[0] = (a + 1 < a) ? 1 : 0;   // INT_MAX + 1 wraps to INT_MIN -> 1
    gOut[1] = (a + a) / 2;           // -2 / 2 -> -1
    int64_t b = int64_t(a) << 32 | 0xffffffffll;    // INT64_MAX
    gOut[2] = (b + 1 < b) ? 1 : 0;   // -> 1
}
// CHECK: type: int32_t
// CHECK-NEXT: 1
// CHECK-NEXT: -1
// CHECK-NEXT: 1

// Metal: an int8_t literal is emitted as `int8_t(1)`, which Metal resolves to the `int` overload.
// Run:      slangc F42-metal-int8-literal.slang -target metal -entry computeMain -stage compute -o x.metal
//           then run x.metal on the device (tools/mtlrun.m)
// Expected: -128 -128 1
// Observed: Metal (M4 Pro): -128 -2147483648 33554431.  Mac vk: as expected.
// Emitted:  `reverse_bits(char(...))` for the run-time value, `reverse_bits(int8_t(1))` for the
//           literal (slang-emit-c-like.cpp:1339 writes `int8_t(`; slang-emit-metal.cpp:1290 names
//           the type `char`). In MSL int8_t is `signed char`, a different type from `char`.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

// reversebits on an int8_t constant. Documented: bits reversed within the value's own 8 bits.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[1], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = int(reversebits(int8_t(gIn[0])));  // -128
    gOut[1] = int(reversebits(int8_t(1)));        // -128
    gOut[2] = int(reversebits(int8_t(-128)));     // 1
}
// CHECK: type: int32_t
// CHECK-NEXT: -128
// CHECK-NEXT: -128
// CHECK-NEXT: 1

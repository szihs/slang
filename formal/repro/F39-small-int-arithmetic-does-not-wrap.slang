// 8/16-bit integer arithmetic does not wrap on the C++, CUDA and Metal targets.
// Run:      slang-test tests/<dir>/F39-small-int-arithmetic-does-not-wrap.slang   (file must sit under tests/)
// Expected: 1 1 1 0 0 127   (spec types-fundamental.md:82: all integer arithmetic wraps)
// Observed: cpu (Mac and Linux), cuda, Metal: 1 0 0 0 0 255.  llvm and vk: 1 1 1 0 0 127.
// Emitted:  C++ `if((b_0 - a_0) == uint8_t(2U))` and `int32_t((a_0 << int(1)) >> int(1))`: the
//           arithmetic is done in promoted `int`, and the explicit uint8_t(...) cast is dropped.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

// 8/16-bit arithmetic must wrap at the type's width (spec types-fundamental.md:82).
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[255 1 127], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    uint8_t a = uint8_t(gIn[0]);    // 255
    uint8_t b = uint8_t(gIn[1]);    // 1
    int8_t c = int8_t(gIn[2]);      // 127
    gOut[0] = (a + b == uint8_t(0)) ? 1 : 0;   // 255 + 1 wraps to 0      -> 1
    gOut[1] = (b - a == uint8_t(2)) ? 1 : 0;   // 1 - 255 wraps to 2      -> 1
    gOut[2] = (c + int8_t(1) < int8_t(0)) ? 1 : 0; // 127 + 1 wraps to -128 -> 1
    gOut[3] = int(a + b);                      // 0
    uint8_t s = a + b;
    gOut[4] = int(s);                          // 0
    gOut[5] = int(uint8_t(a << 1) >> 1);       // 127
}
// CHECK: type: int32_t
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 0
// CHECK-NEXT: 0
// CHECK-NEXT: 127

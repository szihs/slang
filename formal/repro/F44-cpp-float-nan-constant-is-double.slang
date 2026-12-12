// C++ and CUDA targets: a float NaN constant is written as the double expression (0.0 / 0.0).
// Run:      slang-test tests/<dir>/F44-cpp-float-nan-constant-is-double.slang   (file must sit under tests/)
// Expected: 1 (x + NaN is a float NaN)
// Observed: cpu (Mac and Linux) and cuda: 0 0.  llvm: 1.  Linux vk: 1.  Mac vk (MoltenVK): 0 0, which
//           is Metal fast-math dropping the NaN, not this defect.
// Emitted:  slang_bit_cast<uint32_t>(x + (0.0 / 0.0)): the sum is a double, and the cast reads its low
//           32 bits, which are 0 (slang-emit-cpp.cpp:1110; CUDA shares the emitter).
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1 (GCC 13.3, CUDA 12.9, GTX 1650).
// Not a regression test yet.

//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[1.0], stride=4):name=gIn
RWStructuredBuffer<float> gIn;
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=gOut
RWStructuredBuffer<uint> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    float x = gIn[0];                              // 1.0 at run time
    uint b = bit_cast<uint>(x + (0.0f / 0.0f));    // a float NaN
    gOut[0] = (((b >> 23) & 0xff) == 255 && (b & 0x7fffff) != 0) ? 1 : 0;   // is it a NaN? -> 1
    gOut[1] = b;
}
// CHECK: type: uint32_t
// CHECK-NEXT: 1

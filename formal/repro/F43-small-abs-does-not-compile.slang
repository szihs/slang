// abs() on int8_t / int16_t does not compile for the C++ or CUDA targets.
// Run:      slang-test tests/<dir>/F43-small-abs-does-not-compile.slang
// Expected: 5 7
// Observed: cpu: "use of undeclared identifier 'I8_abs'" and 'I16_abs'.  llvm, vk, Metal: 5 7.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-5 -7], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = int(abs(int8_t(gIn[0])));
    gOut[1] = int(abs(int16_t(gIn[1])));
}
// CHECK: type: int32_t
// CHECK-NEXT: 5
// CHECK-NEXT: 7

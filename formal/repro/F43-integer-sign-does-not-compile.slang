// sign() on an integer does not compile for the C++, CUDA or Metal targets.
// Run:      slang-test tests/<dir>/F43-integer-sign-does-not-compile.slang
//           slangc ... -target metal, then compile the MSL
// Expected: -1 0 1   (hlsl.meta.slang:16090: sign on integers returns -1, 0 or 1)
// Observed: cpu: "use of undeclared identifier 'I32_sign'"; cuda: "identifier \"I32_sign\" is
//           undefined"; Metal: "call to 'sign' is ambiguous".  llvm and vk: -1 0 1.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-5 0 7], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = sign(gIn[0]);
    gOut[1] = sign(gIn[1]);
    gOut[2] = sign(gIn[2]);
}
// CHECK: type: int32_t
// CHECK-NEXT: -1
// CHECK-NEXT: 0
// CHECK-NEXT: 1

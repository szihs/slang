// Signed % with a negative operand on Vulkan.
// Run:      slang-test tests/<dir>/F41-signed-remainder-vulkan.slang
// Expected: -1 -1 -1 1 1 -1 -2 -1 -1 -1   (spec expressions-operators.md:68-70: sign of lhs)
// Observed: Linux vk (GTX 1650, driver 575.64.03): 1 1 1 7 7 -1 2 0 1 1 (the unsigned remainder).
//           Mac vk (MoltenVK), cpu, cuda: as expected.
// Emitted:  `OpSRem %int %a %b` (slang-emit-spirv.cpp:874). The Vulkan spec ("Vulkan Environment
//           for SPIR-V", precision and operation of SPIR-V instructions) says that for OpSRem and
//           OpSMod the result is undefined if either operand is negative. `a - (a / b) * b`
//           (slot 5) is correct on the same driver.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

// Variants of signed % on Vulkan. Spec: result has the sign of lhs.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-7 2 7 -2 -8 3], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    int a = gIn[0], b = gIn[1], c = gIn[2], d = gIn[3];
    gOut[0] = a % b;          // -7 % 2  == -1
    gOut[1] = a % 2;          // -1
    gOut[2] = -7 % b;         // -1
    gOut[3] = c % d;          //  7 % -2 == 1
    gOut[4] = c % -2;         //  1
    gOut[5] = a - (a / b) * b;// -1
    gOut[6] = gIn[4] % gIn[5];// -8 % 3 == -2
    gOut[7] = a % 3;          // -7 % 3 == -1
    gOut[8] = int(int64_t(a) % int64_t(b)); // -1
    gOut[9] = int(int16_t(a) % int16_t(b)); // -1
}
// CHECK: type: int32_t
// CHECK-NEXT: -1
// CHECK-NEXT: -1
// CHECK-NEXT: -1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: -1
// CHECK-NEXT: -2
// CHECK-NEXT: -1
// CHECK-NEXT: -1
// CHECK-NEXT: -1

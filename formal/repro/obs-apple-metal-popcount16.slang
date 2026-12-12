// Third-party: Apple's Metal compiler returns popcount of the 32-bit value for a 16-bit operand.
// Run:      slangc ... -target metal, then run on the device (tools/mtlrun.m)
// Expected: 16 1 16 1
// Observed: Metal (M4 Pro): 32 17 32 17.  Slang's MSL is `popcount((ushort(...)))`.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

// countbits on 16-bit values read at run time. Documented: bits set at the value's own width.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-1 -32768], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = int(countbits(uint16_t(gIn[0])));  // 16
    gOut[1] = int(countbits(uint16_t(gIn[1])));  // 1
    gOut[2] = int(countbits(int16_t(gIn[0])));   // 16
    gOut[3] = int(countbits(int16_t(gIn[1])));   // 1
}
// CHECK: type: int32_t
// CHECK-NEXT: 16
// CHECK-NEXT: 1
// CHECK-NEXT: 16
// CHECK-NEXT: 1

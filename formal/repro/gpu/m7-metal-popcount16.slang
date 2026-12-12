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

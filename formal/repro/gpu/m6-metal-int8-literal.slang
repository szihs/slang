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

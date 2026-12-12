// F11: firstbitlow on int16_t and uint8_t. CHECK lines hold the documented values.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type

//TEST_INPUT:ubuffer(data=[8 -32768 128 0], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<uint> gOut;

[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = firstbitlow(int16_t(gIn[0]));   // 3
    gOut[1] = firstbitlow(int16_t(gIn[1]));   // 15
    gOut[2] = firstbitlow(uint8_t(gIn[2]));   // 7
    gOut[3] = firstbitlow(uint8_t(gIn[3]));   // 0xffffffff
}
// CHECK: type: uint32_t
// CHECK-NEXT: 3
// CHECK-NEXT: 15
// CHECK-NEXT: 7
// CHECK-NEXT: 4294967295

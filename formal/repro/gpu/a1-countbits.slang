// Part A1: countbits on 8/16-bit values, run-time (0..7) and literal (8..15) operands.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-1 -128 -32768 1], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = countbits(int8_t(gIn[0]));    // 8
    gOut[1] = countbits(int8_t(gIn[1]));    // 1
    gOut[2] = countbits(int16_t(gIn[0]));   // 16
    gOut[3] = countbits(int16_t(gIn[2]));   // 1
    gOut[4] = countbits(uint8_t(gIn[0]));   // 8
    gOut[5] = countbits(uint8_t(gIn[1]));   // 1
    gOut[6] = countbits(uint16_t(gIn[0]));  // 16
    gOut[7] = countbits(uint16_t(gIn[2]));  // 1
    gOut[8] = countbits(int8_t(-1));
    gOut[9] = countbits(int8_t(-128));
    gOut[10] = countbits(int16_t(-1));
    gOut[11] = countbits(int16_t(-32768));
    gOut[12] = countbits(uint8_t(255));
    gOut[13] = countbits(uint8_t(128));
    gOut[14] = countbits(uint16_t(65535));
    gOut[15] = countbits(uint16_t(32768));
}
// CHECK: type: int32_t
// CHECK-NEXT: 8
// CHECK-NEXT: 1
// CHECK-NEXT: 16
// CHECK-NEXT: 1
// CHECK-NEXT: 8
// CHECK-NEXT: 1
// CHECK-NEXT: 16
// CHECK-NEXT: 1
// CHECK-NEXT: 8
// CHECK-NEXT: 1
// CHECK-NEXT: 16
// CHECK-NEXT: 1
// CHECK-NEXT: 8
// CHECK-NEXT: 1
// CHECK-NEXT: 16
// CHECK-NEXT: 1

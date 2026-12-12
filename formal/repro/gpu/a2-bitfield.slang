// Part A2: bitfieldInsert/Extract on 8/16-bit touching the sign bit, and full width 32.
// 0..5 run-time, 6..11 literal; 12..15 full-width uint run-time, 16..17 full-width literal.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
// gIn: 0, 1, 7, 15, 1, -128, -32768, 128, 0x12345678, 0x11111111, 0x22222222, 0, 32
//TEST_INPUT:ubuffer(data=[0 1 7 15 1 -128 -32768 128 305419896 286331153 572662306 0 32], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = int(bitfieldInsert(int8_t(gIn[0]), int8_t(gIn[1]), uint(gIn[2]), uint(gIn[4])));  // -128
    gOut[1] = int(bitfieldInsert(int16_t(gIn[0]), int16_t(gIn[1]), uint(gIn[3]), uint(gIn[4]))); // -32768
    gOut[2] = int(bitfieldExtract(int8_t(gIn[5]), uint(gIn[2]), uint(gIn[4])));   // -1 (sign-extended 1-bit field)
    gOut[3] = int(bitfieldExtract(int16_t(gIn[6]), uint(gIn[3]), uint(gIn[4])));  // -1
    gOut[4] = int(bitfieldExtract(uint8_t(gIn[7]), uint(gIn[2]), uint(gIn[4])));  // 1
    gOut[5] = int(bitfieldExtract(int8_t(gIn[5]), 0u, 8u));                        // -128
    gOut[6] = int(bitfieldInsert(int8_t(0), int8_t(1), 7, 1));
    gOut[7] = int(bitfieldInsert(int16_t(0), int16_t(1), 15, 1));
    gOut[8] = int(bitfieldExtract(int8_t(-128), 7, 1));
    gOut[9] = int(bitfieldExtract(int16_t(-32768), 15, 1));
    gOut[10] = int(bitfieldExtract(uint8_t(128), 7, 1));
    gOut[11] = int(bitfieldExtract(int8_t(-128), 0, 8));
    gOut[12] = int(bitfieldExtract(uint(gIn[8]), 0, 32));                         // 0x12345678
    gOut[13] = int(bitfieldInsert(uint(gIn[9]), uint(gIn[10]), 0, 32));           // 0x22222222
    gOut[14] = int(bitfieldExtract(uint(gIn[8]), uint(gIn[11]), uint(gIn[12])));  // 0x12345678
    gOut[15] = int(bitfieldInsert(uint(gIn[9]), uint(gIn[10]), uint(gIn[11]), uint(gIn[12]))); // 0x22222222
    gOut[16] = int(bitfieldExtract(0x12345678u, 0, 32));
    gOut[17] = int(bitfieldInsert(0x11111111u, 0x22222222u, 0, 32));
}
// CHECK: type: int32_t
// CHECK-NEXT: -128
// CHECK-NEXT: -32768
// CHECK-NEXT: -1
// CHECK-NEXT: -1
// CHECK-NEXT: 1
// CHECK-NEXT: -128
// CHECK-NEXT: -128
// CHECK-NEXT: -32768
// CHECK-NEXT: -1
// CHECK-NEXT: -1
// CHECK-NEXT: 1
// CHECK-NEXT: -128
// CHECK-NEXT: 305419896
// CHECK-NEXT: 572662306
// CHECK-NEXT: 305419896
// CHECK-NEXT: 572662306
// CHECK-NEXT: 305419896
// CHECK-NEXT: 572662306

// F12: bitfieldInsert on 8/16-bit that sets the sign bit. CHECK lines hold the
// documented values.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type

// gIn: base, insert, offset8, offset16, bits
//TEST_INPUT:ubuffer(data=[0 1 7 15 1], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;

[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = int(bitfieldInsert(int8_t(gIn[0]), int8_t(gIn[1]), 7, 1));                     // -128
    gOut[1] = int(bitfieldInsert(int16_t(gIn[0]), int16_t(gIn[1]), 15, 1));                  // -32768
    gOut[2] = int(bitfieldInsert(int8_t(gIn[0]), int8_t(gIn[1]), uint(gIn[2]), uint(gIn[4])));   // -128
    gOut[3] = int(bitfieldInsert(int16_t(gIn[0]), int16_t(gIn[1]), uint(gIn[3]), uint(gIn[4]))); // -32768
}
// CHECK: type: int32_t
// CHECK-NEXT: -128
// CHECK-NEXT: -32768
// CHECK-NEXT: -128
// CHECK-NEXT: -32768

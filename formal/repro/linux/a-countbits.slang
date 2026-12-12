// F8: countbits on signed 8/16-bit values. CHECK lines hold the documented
// values (bits set in the value at its own width); slang-test prints the
// actual buffer when they differ.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type

//TEST_INPUT:ubuffer(data=[-1 -128 -32768 1], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<uint> gOut;

[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = countbits(int8_t(gIn[0]));    // int8_t(-1)       -> 8
    gOut[1] = countbits(int8_t(gIn[1]));    // int8_t(-128)     -> 1
    gOut[2] = countbits(int16_t(gIn[0]));   // int16_t(-1)      -> 16
    gOut[3] = countbits(int16_t(gIn[2]));   // int16_t(-32768)  -> 1
    gOut[4] = countbits(uint8_t(gIn[0]));   // uint8_t(0xff)    -> 8
    gOut[5] = countbits(uint8_t(gIn[1]));   // uint8_t(0x80)    -> 1
    gOut[6] = countbits(uint16_t(gIn[0]));  // uint16_t(0xffff) -> 16
    gOut[7] = countbits(uint16_t(gIn[2]));  // uint16_t(0x8000) -> 1
    gOut[8] = countbits(int(gIn[0]));       // int(-1)          -> 32
    gOut[9] = countbits(uint(gIn[0]));      // uint(0xffffffff) -> 32
    gOut[10] = countbits(int(gIn[1]));      // int(-128)        -> 25
    gOut[11] = countbits(int8_t(gIn[3]));   // int8_t(1)        -> 1
}
// CHECK: type: uint32_t
// CHECK-NEXT: 8
// CHECK-NEXT: 1
// CHECK-NEXT: 16
// CHECK-NEXT: 1
// CHECK-NEXT: 8
// CHECK-NEXT: 1
// CHECK-NEXT: 16
// CHECK-NEXT: 1
// CHECK-NEXT: 32
// CHECK-NEXT: 32
// CHECK-NEXT: 25
// CHECK-NEXT: 1

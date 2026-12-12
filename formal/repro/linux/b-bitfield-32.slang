// F13: full-width bitfieldExtract / bitfieldInsert on uint. CHECK lines hold
// the documented values.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type

// gIn: x = 0x12345678, base = 0x11111111, ins = 0x22222222, offset 0, bits 32
//TEST_INPUT:ubuffer(data=[305419896 286331153 572662306 0 32], stride=4):name=gIn
RWStructuredBuffer<uint> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<uint> gOut;

[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = bitfieldExtract(gIn[0], 0, 32);                    // 0x12345678
    gOut[1] = bitfieldInsert(gIn[1], gIn[2], 0, 32);             // 0x22222222
    gOut[2] = bitfieldExtract(gIn[0], gIn[3], gIn[4]);           // 0x12345678
    gOut[3] = bitfieldInsert(gIn[1], gIn[2], gIn[3], gIn[4]);    // 0x22222222
}
// CHECK: type: uint32_t
// CHECK-NEXT: 305419896
// CHECK-NEXT: 572662306
// CHECK-NEXT: 305419896
// CHECK-NEXT: 572662306

// 8/16-bit arithmetic must wrap at the type's width (spec types-fundamental.md:82).
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[255 1 127], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    uint8_t a = uint8_t(gIn[0]);    // 255
    uint8_t b = uint8_t(gIn[1]);    // 1
    int8_t c = int8_t(gIn[2]);      // 127
    gOut[0] = (a + b == uint8_t(0)) ? 1 : 0;   // 255 + 1 wraps to 0      -> 1
    gOut[1] = (b - a == uint8_t(2)) ? 1 : 0;   // 1 - 255 wraps to 2      -> 1
    gOut[2] = (c + int8_t(1) < int8_t(0)) ? 1 : 0; // 127 + 1 wraps to -128 -> 1
    gOut[3] = int(a + b);                      // 0
    uint8_t s = a + b;
    gOut[4] = int(s);                          // 0
    gOut[5] = int(uint8_t(a << 1) >> 1);       // 127
}
// CHECK: type: int32_t
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 0
// CHECK-NEXT: 0
// CHECK-NEXT: 127

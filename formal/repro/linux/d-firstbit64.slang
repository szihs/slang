// F9: 64-bit firstbithigh / firstbitlow. CHECK lines hold the documented values.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type

// (lo, hi) pairs: 1, 1<<63, 1<<40, 0x100000001
//TEST_INPUT:ubuffer(data=[1 0 0 2147483648 0 256 1 1], stride=4):name=gIn
RWStructuredBuffer<uint> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<uint> gOut;

[numthreads(1, 1, 1)]
void computeMain()
{
    for (int i = 0; i < 4; i++)
    {
        uint64_t v = (uint64_t(gIn[2 * i + 1]) << 32) | uint64_t(gIn[2 * i]);
        gOut[2 * i] = firstbithigh(v);
        gOut[2 * i + 1] = firstbitlow(v);
    }
}
// CHECK: type: uint32_t
// CHECK-NEXT: 0
// CHECK-NEXT: 0
// CHECK-NEXT: 63
// CHECK-NEXT: 63
// CHECK-NEXT: 40
// CHECK-NEXT: 40
// CHECK-NEXT: 32
// CHECK-NEXT: 0

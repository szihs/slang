// Signed int overflow must wrap (spec types-fundamental.md:82). a = INT_MAX read at run time.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[2147483647], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    int a = gIn[0];
    gOut[0] = (a + 1 < a) ? 1 : 0;   // INT_MAX + 1 wraps to INT_MIN -> 1
    gOut[1] = (a + a) / 2;           // -2 / 2 -> -1
    int64_t b = int64_t(a) << 32 | 0xffffffffll;    // INT64_MAX
    gOut[2] = (b + 1 < b) ? 1 : 0;   // -> 1
}
// CHECK: type: int32_t
// CHECK-NEXT: 1
// CHECK-NEXT: -1
// CHECK-NEXT: 1

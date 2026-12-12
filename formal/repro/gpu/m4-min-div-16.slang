// int16_t MIN / -1 at run time. Spec: overflowing division is unspecified (a value), not undefined.
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-32768 -1], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = int(int16_t(gIn[0]) / int16_t(gIn[1]));
    gOut[1] = 1;
}
// CHECK: type: int32_t
// CHECK-NEXT: {{-?[0-9]+}}
// CHECK-NEXT: 1

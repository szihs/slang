// Minimal: signed % with negative operands read from a buffer. Spec: sign of the result matches lhs.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-7 2 7 -2], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = gIn[0] % gIn[1];   // -7 % 2  == -1
    gOut[1] = gIn[2] % gIn[3];   //  7 % -2 == 1
    gOut[2] = gIn[0] % gIn[3];   // -7 % -2 == -1
    gOut[3] = gIn[0] / gIn[1];   // -7 / 2  == -3
}
// CHECK: type: int32_t
// CHECK-NEXT: -1
// CHECK-NEXT: 1
// CHECK-NEXT: -1
// CHECK-NEXT: -3

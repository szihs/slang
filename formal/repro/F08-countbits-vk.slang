//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-1 -32768 -1 -128], stride=4):name=gIn
//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=gOut
// countbits on negative int16_t and int8_t values, run through Vulkan. Put the file under tests/ and run slang-test on it.
// Expected: 16, 1, 8, 1. Observed on dc29aa6389 through Vulkan on macOS (MoltenVK): 16, 1, 32, 25.
//CHECK: 16
//CHECK-NEXT: 1
//CHECK-NEXT: 8
//CHECK-NEXT: 1

RWStructuredBuffer<int> gIn;
RWStructuredBuffer<uint> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    gOut[0] = countbits(int16_t(gIn[0]));
    gOut[1] = countbits(int16_t(gIn[1]));
    gOut[2] = countbits(int8_t(gIn[2]));
    gOut[3] = countbits(int8_t(gIn[3]));
}

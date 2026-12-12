//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[0 1], stride=4):name=gIn
//TEST_INPUT:ubuffer(data=[0], stride=4):out,name=gOut
// bitfieldInsert into the sign bit of an int8_t, run through Vulkan. Put the file under tests/ and run slang-test on it.
// Expected: -128. Observed on dc29aa6389 through Vulkan on macOS (MoltenVK): 128, and the test fails.
//CHECK: -128

RWStructuredBuffer<int> gIn;
RWStructuredBuffer<int> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    int8_t base = int8_t(gIn[0]);
    int8_t ins = int8_t(gIn[1]);
    gOut[0] = int(bitfieldInsert(base, ins, 7, 1));
}

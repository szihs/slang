//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[3735928559 195948557 305419896], stride=4):name=gIn
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=gOut
// Full-width bitfieldExtract and bitfieldInsert, through Vulkan and the slang-test CPU backend. Put the file under tests/ and run slang-test on it.
// Expected: 3735928559 (0xdeadbeef), 305419896 (0x12345678). Observed on dc29aa6389: vk passes; cpu gives 3735928559, 465434237.
//CHECK: 3735928559
//CHECK-NEXT: 305419896

RWStructuredBuffer<uint> gIn;
RWStructuredBuffer<uint> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    gOut[0] = bitfieldExtract(gIn[0], 0, 32);
    gOut[1] = bitfieldInsert(gIn[1], gIn[2], 0, 32);
}

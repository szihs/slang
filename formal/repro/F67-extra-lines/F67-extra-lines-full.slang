//TEST:COMPARE_COMPUTE(targets=cpu):
// slang-test ignores output lines past the end of the stored expectation of a compute test.
// The control for F67-extra-lines.slang: the same program, with all four values stored.
//           slang-test tests/<folder>/F67-extra-lines.slang tests/<folder>/F67-extra-lines-full.slang
// Observed: F67-extra-lines.slang passes. Its expectation has one line, `1`. The program writes
//           1, 99, 99, 99, so the three values 99 (hex 63) are not compared.
//           F67-extra-lines-full.slang (the same program, with the four lines 1 2 3 4 stored) fails.
// Compiler at dc29aa6389. Not a regression test yet.

//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=outputBuffer
RWStructuredBuffer<int> outputBuffer;

[numthreads(4, 1, 1)]
void computeMain(uint3 tid : SV_DispatchThreadID)
{
    // The test means to write 1, 2, 3, 4. Only the first value is correct.
    outputBuffer[tid.x] = (tid.x == 0) ? 1 : 99;
}

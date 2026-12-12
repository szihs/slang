// Control for F103: the same loop, but the loop condition is read at run time.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc F103-control-run-time-condition.slang -target spirv -entry computeMain -stage compute -o x.spv
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)]
void computeMain()
{
    uint v = inBuf[0];
    do
    {
        if (inBuf[1] == 3)
            continue;
        v++;
    } while (inBuf[2] != 0);
    outBuf[0] = v;
}

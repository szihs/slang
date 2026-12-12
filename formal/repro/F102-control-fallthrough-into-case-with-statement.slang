// Control for F102: the same switch, but the case that gets the fall-through has a statement.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc F102-control-fallthrough-into-case-with-statement.slang -target spirv -entry computeMain -stage compute -o x.spv
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)]
void computeMain()
{
    uint v = inBuf[0];
    switch (inBuf[1])
    {
    case 4:
        v += 1;
    case 3:
        v += 2;
        break;
    }
    outBuf[0] = v;
}

// Control for F105: the same program, but the switch reads a value at run time.
// Run:      slangc F105-control-run-time-switch.slang -target hlsl -entry computeMain -stage compute -o x.hlsl
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)]
void computeMain()
{
    uint v = inBuf[1];
    do { S9: switch (inBuf[2]) { case 0u: do { if (inBuf[0] >= v) break S9; } while (false); v += 1u; } } while (false);
    outBuf[0] = v;
}

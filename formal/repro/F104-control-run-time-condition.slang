// Control for F104: the same deferred assignment, but without the outer `?:` on a constant.
// Run:      slangc F104-control-run-time-condition.slang -target hlsl -entry computeMain -stage compute -o x.hlsl
//           slangc F104-control-run-time-condition.slang -target spirv -entry computeMain -stage compute -o x.spv
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)]
void computeMain()
{
    uint v = inBuf[0];
    {
        defer v = (inBuf[1] > 2u ? 3u : 4u);
    }
    outBuf[0] = v;
}

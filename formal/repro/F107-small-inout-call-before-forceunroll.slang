// F107, smaller form: a call with an `inout` argument in an earlier `do` loop makes a later
// `[ForceUnroll]` loop with the literal bound 3 fail.
// Run:      slangc F107-small-inout-call-before-forceunroll.slang -target hlsl -entry computeMain -stage compute -o x.hlsl
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
uint f0(inout uint st) { return 5u; }
[numthreads(1,1,1)]
void computeMain()
{
    uint st = inBuf[0];
    L3: do
    {
        switch (inBuf[1])
        {
        case 4u:
            if (f0(st) >= 3u)
            {
                break L3;
            }
        case 2u:
            continue;
        }
    } while (false);
    [ForceUnroll] for (uint i = 0u; i < 3u; i++)
    {
        st = st * 3u + 1u;
    }
    outBuf[0] = st;
}

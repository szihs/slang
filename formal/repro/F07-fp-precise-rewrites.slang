// Float rewrites applied under -fp-mode precise.
// Run:      slangc F07-fp-precise-rewrites.slang -target hlsl -entry computeMain -stage compute -fp-mode precise -o x.hlsl
// Observed: x + 0.0f, x - (-0.0f) emitted as x; x - x emitted as 0.0f. IEEE: -0 + 0 = +0, inf - inf = NaN.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<float> inF;
RWStructuredBuffer<float> outF;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    float x = inF[0];
    outF[0] = x + 0.0f;
    outF[1] = x - (-0.0f);
    outF[2] = x - x;
    outF[3] = x * 0.0f;
    outF[4] = x + (-0.0f);
}

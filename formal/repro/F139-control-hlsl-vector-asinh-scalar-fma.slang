// Control for F139: asinh, acosh and atanh of a float vector and fma of a float scalar give HLSL that dxc accepts.
// slangc F139-control-hlsl-vector-asinh-scalar-fma.slang -target hlsl -entry computeMain -stage compute -profile sm_6_2 -o xc.hlsl
// dxc -T cs_6_2 -E computeMain -HV 2021 xc.hlsl   -> no error
RWStructuredBuffer<float> b;
[numthreads(1, 1, 1)] void computeMain()
{
    float2 m = float2(b[0], b[1]);
    float2 r = asinh(m) + acosh(m + 2.0) + atanh(m * 0.1);
    float v = fma(b[4], b[7], b[10]);
    b[13] = r.x + r.y + v;
}

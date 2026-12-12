// HLSL output calls functions HLSL does not have, no autodiff involved: asinh/acosh/atanh of a matrix are
// emitted as asinh(m) etc. (the scalar and vector forms are expanded to log/sqrt formulas), and fma of a
// float vector is emitted as fma(a, b, c) (HLSL fma takes only double). dxc rejects both.
// slangc hlsl-matrix-asinh-vector-fma.slang -target hlsl -entry computeMain -stage compute -profile sm_6_2 -o x.hlsl
// dxc -T cs_6_2 -E computeMain -HV 2021 x.hlsl   -> "use of undeclared identifier 'asinh'", "no matching function for call to 'fma'"
RWStructuredBuffer<float> b;
[numthreads(1, 1, 1)] void computeMain()
{
    float2x2 m = float2x2(b[0], b[1], b[2], b[3]);
    float2x2 r = asinh(m) + acosh(m + 2.0) + atanh(m * 0.1);
    float3 v = fma(float3(b[4], b[5], b[6]), float3(b[7], b[8], b[9]), float3(b[10], b[11], b[12]));
    b[13] = r[0][0] + r[1][1] + v.x + v.y + v.z;
}

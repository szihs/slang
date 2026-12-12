// guide :638-662 completed (bodies, return). slangc -target hlsl -entry main -stage compute
[PrimalSubstitute(sampleTextureBilinear_reference)]
float4 sampleTextureBilinear(Texture2D<float4> x, float2 loc)
{
    SamplerState s;
    return x.SampleLevel(s, loc, 0);
}
[Differentiable]
float4 sampleTextureBilinear_reference(Texture2D<float4> x, float2 loc)
{
    return float4(loc.x * loc.y, loc.x, loc.y, 1.0);
}
[Differentiable]
float computePixel(Texture2D<float> x, float a, float b)
{
    // as written: x is Texture2D<float> but sampleTextureBilinear takes Texture2D<float4>
    float4 sample1 = sampleTextureBilinear(x, float2(a, 1));
    return sample1.x * b;
}
Texture2D<float> tex;
RWStructuredBuffer<float> outp;
[numthreads(1,1,1)]
void main()
{
    var pa = diffPair(1.0);
    var pb = diffPair(2.0);
    bwd_diff(computePixel)(tex, pa, pb, 1.0);
    outp[0] = pa.d;
}

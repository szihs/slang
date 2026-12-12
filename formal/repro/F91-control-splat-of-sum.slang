// Control for F91: when the argument of the splat is not a cast, the Metal output compiles.
// Run:      slangc F91-control-splat-of-sum.slang -target metal -entry computeMain -stage compute -o y.metal
// Observed: slangc writes `float3 r_0 = (((float4((float(_S1) + 1.0f)) ) * (m_0)));`. The Metal
//           compiler accepts it, and the program gives 30 78 126.
//TEST_INPUT:ubuffer(data=[1 2 3 4 5 6 7 8 9 10 11 12 2], stride=4):name=inB
RWStructuredBuffer<int> inB;
//TEST_INPUT:ubuffer(data=[0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[noinline] int get(int k) { return inB[k]; }
[numthreads(1,1,1)] void computeMain()
{
    float3x4 m = float3x4(inB[0], inB[1], inB[2], inB[3], inB[4], inB[5], inB[6], inB[7], inB[8], inB[9], inB[10], inB[11]);
    int s = get(12);
    float3 r = mul(m, float4(float(s) + 1.0));    // expected (30, 78, 126)
    outB[0] = int(r.x); outB[1] = int(r.y); outB[2] = int(r.z);
}

// Metal: mul(M, float4(float(s))) is emitted as text that the Metal compiler parses as a declaration.
// Run:      slangc F91-metal-mul-splat-vexing-parse.slang -target metal -entry computeMain -stage compute -o x.metal
// Observed: slangc exits 0; x.metal has `float3 r_0 = (((float4(float(_S1)) ) * (m_0)));`. The Metal
//           compiler reads `(float4(float(_S1)))` as a cast to the function type `float4 (float)`:
//           "error: indirection requires pointer operand ('matrix<float, int(3), int(4)>' invalid)".
// Expected: (20, 52, 84).
// Mac debug build at 986e2f3d82; Metal compiled through formal/tools/mtlrun.m.
//TEST_INPUT:ubuffer(data=[1 2 3 4 5 6 7 8 9 10 11 12 2], stride=4):name=inB
RWStructuredBuffer<int> inB;
//TEST_INPUT:ubuffer(data=[0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[noinline] int get(int k) { return inB[k]; }
[numthreads(1,1,1)] void computeMain()
{
    float3x4 m = float3x4(inB[0], inB[1], inB[2], inB[3], inB[4], inB[5], inB[6], inB[7], inB[8], inB[9], inB[10], inB[11]);
    int s = get(12);
    float3 r = mul(m, float4(float(s)));          // expected (20, 52, 84)
    outB[0] = int(r.x); outB[1] = int(r.y); outB[2] = int(r.z);
}

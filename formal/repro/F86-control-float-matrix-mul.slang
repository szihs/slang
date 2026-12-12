// Control for F86: the same products on a float matrix compile on GLSL, Metal and WGSL.
// Run:      slangc F86-control-float-matrix-mul.slang -target glsl -entry computeMain -stage compute -o y.glsl && glslangValidator --target-env vulkan1.2 -S comp y.glsl
//           slangc F86-control-float-matrix-mul.slang -target metal -entry computeMain -stage compute -o y.metal
// Observed: glslang accepts the GLSL. The Metal output compiles and gives 4 10 5 7 9 14 32 77.
//TEST_INPUT:ubuffer(data=[1 2 3 4 5 6], stride=4):name=inB
RWStructuredBuffer<int> inB;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[numthreads(1,1,1)] void computeMain()
{
    float2x3 m = float2x3(inB[0], inB[1], inB[2], inB[3], inB[4], inB[5]);   // rows (1 2 3), (4 5 6)
    float2 a = mul(m, float3(1, 0, 1));      // (4, 10)
    float3 b = mul(float2(1, 1), m);         // (5, 7, 9)
    float2x2 c = mul(m, transpose(m));       // (14 32; 32 77)
    outB[0] = int(a.x); outB[1] = int(a.y); outB[2] = int(b.x); outB[3] = int(b.y); outB[4] = int(b.z);
    outB[5] = int(c[0][0]); outB[6] = int(c[0][1]); outB[7] = int(c[1][1]);
}

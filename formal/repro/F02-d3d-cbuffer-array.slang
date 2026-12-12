// Spec D3D constant-buffer array rule against DXC and the compiler: float3 a[2]; float b.
// Run:      slangc F02-d3d-cbuffer-array.slang -target dxil -profile cs_6_0 -entry computeMain -o x.dxil -reflection-json x.json
// Observed: Compiler and DXC: b at 28. The spec text gives 24.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

struct S
{
    float3 a[2];
    float b;
    float3x3 m;
    float c;
    int d[1];
    float e;
}
ConstantBuffer<S> gBuf;
RWStructuredBuffer<float> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain() { gOut[0] = gBuf.a[1].x + gBuf.b + gBuf.m[2][2] + gBuf.c + float(gBuf.d[0]) + gBuf.e; }

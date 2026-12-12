// The D3D constant-buffer array rule of the Slang specification against DXC and the compiler.
// Run:      slangc F02-d3d-cbuffer-array-small.slang -target hlsl -entry computeMain -stage compute -o x.hlsl -reflection-json x.json
//           dxc -T cs_6_0 -E computeMain x.hlsl -Fc x.txt
// Observed: reflection and DXC put b at offset 28. The rule of types-array.md gives 24.
// Upstream master dc29aa6389.
struct S { float3 a[2]; float b; }
ConstantBuffer<S> gBuf;
RWStructuredBuffer<float> gOut;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { gOut[0] = gBuf.a[1].x + gBuf.b; }

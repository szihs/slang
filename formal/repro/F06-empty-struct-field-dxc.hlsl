// The struct of F06-empty-struct-field.slang as HLSL source for DXC.
// Run:      dxc -T cs_6_0 -E computeMain F06-empty-struct-field-dxc.hlsl -Fc x.txt
// Observed: DXC puts e at offset 16 and b at offset 16 (Slang reflection and the HLSL that slangc emits: b at 4).
struct E {};
struct S { int a; E e; int b; };
ConstantBuffer<S> gBuf : register(b0);
RWStructuredBuffer<float> gOut : register(u0);
[numthreads(1,1,1)]
void computeMain() { gOut[0] = float(gBuf.a + gBuf.b); }

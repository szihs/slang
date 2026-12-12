// Front-end and IR std140 / D3D rules differ for a field of empty struct type (model); not observable through buffers.
// Run:      slangc F06-empty-struct-field.slang -target spirv-asm -entry computeMain -stage compute -o x.spvasm -reflection-json x.json
// Observed: Model: offsets [0,4,4] against [0,16,16]. The compiler removes the field before layout.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

struct E {}
struct S { int a; E e; int b; }
ConstantBuffer<S> gBuf;
RWStructuredBuffer<float> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain() { gOut[0] = float(gBuf.a + gBuf.b); }

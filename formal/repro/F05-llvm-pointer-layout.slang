// LLVM target: pointer to struct { int3 a; int b; } has three layouts.
// Run:      slangc F05-llvm-pointer-layout.slang -target llvm-shader-ir -entry computeMain -stage compute -o x.ll -reflection-json x.json
// Observed: Emitted code: b at 16, stride 32. Reflection: b at 12, size 16. sizeof(S): 16.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

struct S { int3 a; int b; }
struct Params { S* p; }
ConstantBuffer<Params> gParams;
RWStructuredBuffer<int> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain() { gOut[0] = gParams.p.b + gParams.p[1].b; gOut[1] = sizeof(S); }

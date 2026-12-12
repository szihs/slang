// Variant of F68 where the value comes from a function that returns one of two types as IC.
// Run:      slangc F68-existential-two-levels-up-dynamic.slang -target hlsl -entry computeMain -stage compute -o t.hlsl; echo $?
// Observed: 139 (986e2f3d82).
interface IA { int a(); }
interface IB : IA { }
interface IC : IB { }
struct S : IC { int a() { return 1; } }
struct S2 : IC { int a() { return 2; } }
int useA(IA t) { return t.a(); }
IC pick(int k) { if (k == 0) return S(); return S2(); }
RWStructuredBuffer<int> outputBuffer;
[numthreads(1, 1, 1)]
void computeMain(uint3 tid : SV_DispatchThreadID) { outputBuffer[0] = useA(pick(int(tid.x))); }

// F68 control: the same interfaces as F68-existential-two-levels-up-segfault.slang, but the value
// goes up one level only, or is converted to IA in a variable first, or goes through a generic.
// Run:      slangc F68-control-one-level-and-upcast.slang -target hlsl -entry computeMain -stage compute -o t.hlsl
// Observed: exit 0 (dc29aa6389, Mac debug).
interface IA { int a(); }
interface IB : IA { }
interface IC : IB { }
struct S : IC { int a() { return 1; } }
int useA(IA t) { return t.a(); }
int useB(IB t) { return t.a(); }
int fromCtoB(IC t) { return useB(t); }
int fromCtoAByVariable(IC t) { IA a = t; return a.a(); }
int fromCtoAGeneric<T : IC>(T t) { return useA(t); }
RWStructuredBuffer<int> outputBuffer;
[numthreads(1, 1, 1)]
void computeMain() { S s; outputBuffer[0] = fromCtoB(s) + fromCtoAByVariable(s) + fromCtoAGeneric(s); }

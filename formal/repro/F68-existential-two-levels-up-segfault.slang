// slangc crashes (SIGSEGV, exit 139) when a value typed as interface IC is passed where IA is
// expected and IA is two inheritance levels up (IC : IB, IB : IA).
// Run:      slangc F68-existential-two-levels-up-segfault.slang -target hlsl -entry computeMain -stage compute -o t.hlsl; echo $?
// Observed: 139 for hlsl, spirv, cpp, metal and wgsl at 986e2f3d82 (Mac debug) and for hlsl and
//           spirv at ea72807df1 (Linux release).
// Does not crash: IC to IB (one level), a generic T : IC passed to useA, `IC c = s; IA a = c;`.
// Backtrace: IRBuilder::getSet <- TypeFlowSpecializationContext::analyzeLookupWitnessMethod
// (source/slang/ir-passes/slang-ir-typeflow-specialize.cpp:3403-3480) <- specializeDynamicInsts.
// Same family as open issue shader-slang/slang#14537: `IC c = s; c.a();` on this build is the
// assert that issue reports (slang-ir.cpp(9261): other).
interface IA { int a(); }
interface IB : IA { }
interface IC : IB { }
struct S : IC { int a() { return 1; } }
int useA(IA t) { return t.a(); }
int useC(IC t) { return useA(t); }
RWStructuredBuffer<int> outputBuffer;
[numthreads(1, 1, 1)]
void computeMain() { S s; outputBuffer[0] = useC(s); }

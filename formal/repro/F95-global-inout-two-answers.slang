// A global passed as inout to a function that also uses the global: two answers by target.
// Run:      slang-test tests/<dir>/F95-global-inout-two-answers.slang   (file must sit under tests/;
//           the CHECK line never matches, so the actual output is kept)
// Observed: cpu, llvm and vk print 18 9 (the parameter is the global itself), on the Mac (MoltenVK)
//           and on the Linux release build (NVIDIA). -target exe prints 18 9 too.
//           -target hlsl keeps `void f_0(inout uint p_0)` and `f_0(g_0)`; DXC compiles that to DXIL
//           that passes a copy and writes it back after the call, which computes 9 4. GLSL keeps
//           inout as well, and the WGSL output passes the address of a copy.
// Documents: spec declarations.md:212-219: inout is "copy-in and copy-out"; by-reference is allowed
//           on the assumption that "the arguments for out or in out parameters never alias" (9 4).
//           docs/user-guide/02-conventional-features.md:590-598: an inout parameter has exclusive
//           access; "nothing else should read or write the argument's memory, whether through
//           another parameter, a global variable, or another invocation", else undefined behaviour.
// Mac debug build at 986e2f3d82; same on the July build a9c6ff78e4.
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[4], stride=4):name=inBuf
RWStructuredBuffer<uint> inBuf;
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=outBuf
RWStructuredBuffer<uint> outBuf;
static uint g;
static uint h;
[noinline] void f(inout uint p) { p = p + 5u; g = g * 2u; }
[noinline] void r(inout uint p) { p = p + 5u; h = g; }
[numthreads(1,1,1)]
void computeMain()
{
    g = inBuf[0];
    f(g);            // copy-in/copy-out: 9.  by reference: 18.
    outBuf[0] = g;
    g = inBuf[0];
    r(g);            // callee only reads the global: copy-in/copy-out h = 4; by reference h = 9.
    outBuf[1] = h;
}
// CHECK: NEVER_MATCHES

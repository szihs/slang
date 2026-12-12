// WGSL: copying a ConstantBuffer struct into a RWStructuredBuffer element is an internal error.
// Run:      slangc F84-wgsl-struct-copy-internal-error.slang -target wgsl -entry computeMain -stage compute -o x.wgsl
// Observed: internal error E99999: unimplemented feature in Slang compiler: unexpected IR opcode during
//           code emit (986e2f3d82). -target spirv, hlsl and metal compile the same file.
// Cause:    a copyLogical instruction reaches the emitter; lowerCopyLogical runs only for GLSL
//           (slang-emit.cpp:2819-2820). Public issue #13379 (open) reports it.
struct S { float a; float b; }
ConstantBuffer<S> gBuf;
RWStructuredBuffer<S> gSb;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { gSb[0] = gBuf; }

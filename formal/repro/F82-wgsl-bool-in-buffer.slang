// WGSL: a bool field of a buffer struct is emitted as WGSL bool, which is not allowed in buffers.
// Run:      slangc F82-wgsl-bool-in-buffer.slang -target wgsl -entry computeMain -stage compute -o x.wgsl -reflection-json x.json
// Observed: `@align(4) b_0 : bool` in the var<uniform> struct and in the storage struct (986e2f3d82).
// W3C:      section 6.5.2: the store type of uniform and storage buffer variables must be host-shareable;
//           host-shareable scalars are the numeric ones, so bool is excluded.
// Evidence: emitted text against the W3C text. Public issue #13590 (open) reports the uniform case.
// Lean: Slang.Layout.Wgsl.bool_field_not_host_shareable.
struct S { float a; bool b; }
ConstantBuffer<S> gBuf;
RWStructuredBuffer<S> gSb;
RWStructuredBuffer<float> gOut;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { gOut[0] = float(gBuf.b) + float(gSb[0].b); }

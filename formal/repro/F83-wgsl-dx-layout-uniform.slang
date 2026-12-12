// WGSL with -fvk-use-dx-layout: the option is accepted, and reflection and the emitted struct disagree.
// Run:      slangc F83-wgsl-dx-layout-uniform.slang -target wgsl -entry computeMain -stage compute -o x.wgsl -reflection-json x.json -fvk-use-dx-layout
// Observed: reflection offsets 0, 16, 32, 64. The emitted struct is
//           `@align(16) a : f32, @align(4) b : vec3<f32>, @align(16) c : array<f32, 2>, @align(4) d : f32`,
//           which the W3C rules lay out at 0, 4, 16, 24 (and reject: vec3<f32> needs alignment 16, and a
//           uniform array stride must be a multiple of 16). The compiler's D3D constant-buffer rules give
//           0, 4, 16, 36. Without the option the three agree.
// Evidence: emitted text against the W3C text. Lean: Slang.Layout.Wgsl.dx_layout_three_answers.
struct S { float a; float3 b; float c[2]; float d; }
ConstantBuffer<S> gBuf;
RWStructuredBuffer<float> gOut;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { gOut[0] = gBuf.a + gBuf.b.x + gBuf.c[1] + gBuf.d; }

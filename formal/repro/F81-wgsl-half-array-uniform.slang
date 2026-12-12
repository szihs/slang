// WGSL: an array of half in a uniform buffer is emitted with element type vec8<f16>, which WGSL does not have.
// Run:      slangc F81-wgsl-half-array-uniform.slang -target wgsl -entry computeMain -stage compute -o x.wgsl -reflection-json x.json
// Observed: `@align(16) data_0 : array<vec8<f16>, i32(3)>` (986e2f3d82). The same for half matrix columns,
//           in ConstantBuffer and ParameterBlock.
// W3C:      WGSL has vectors of 2 to 4 components only (the Alignment and Size table, section 14.4.1).
// Cause:    get16ByteAlignedVectorElementCount (slang-ir-lower-buffer-element-type.cpp:426) computes 16 / 2 = 8.
// Evidence: emitted text against the W3C text; no WGSL implementation is installed, so nothing was compiled.
// Lean: Slang.Layout.Wgsl.half_array_uniform_no_layout, half_matrix_uniform_no_layout.
struct S { half a[3]; half2 c[2]; float e; }
ConstantBuffer<S> gBuf;
RWStructuredBuffer<float> gOut;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { gOut[0] = gBuf.a[2] + gBuf.c[1].y + gBuf.e; }

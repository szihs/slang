// WGSL with -fvk-use-dx-layout: a matrix in a structured buffer.
// Run:      slangc F83-wgsl-dx-layout-storage-matrix.slang -target wgsl -entry computeMain -stage compute -o x.wgsl -reflection-json x.json -fvk-use-dx-layout
// Observed: emitted `m_0 : mat2x3<f32>, x_0 : f32`; reflection puts x at 24 (m has size 24); the W3C rules
//           give mat2x3<f32> size 32 and put x at 32.
// Evidence: emitted text against the W3C text.
// a matrix in a structured buffer is emitted as a plain WGSL matrix.
struct S { float2x3 m; float x; }
StructuredBuffer<S> gBuf;
RWStructuredBuffer<float> gOut;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { gOut[0] = gBuf[0].m[1][2] + gBuf[0].x; }

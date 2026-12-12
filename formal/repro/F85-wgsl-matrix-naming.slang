// The WGSL chapter of the user guide states the matrix type translation backwards.
// Run:      slangc F85-wgsl-matrix-naming.slang -target wgsl -entry computeMain -stage compute
// Observed: float2x3 (2 rows, 3 columns) is emitted as mat2x3<f32>   (986e2f3d82)
// Guide:    docs/user-guide/a2-03-wgsl-target-specific.md:173 says an m-row-by-n-column matrix "is
//           translated to `mat[n]x[m]`", which would be mat3x2.
RWStructuredBuffer<float> gOut;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { float2x3 m = float2x3(1,2,3,4,5,6); gOut[0] = m[1][2]; }

// Control for F92: the element-wise product `a * b` of two matrices compiles on Metal and WGSL.
// Run:      slangc F92-control-matrix-multiply-elementwise.slang -target metal -entry computeMain -stage compute -o y.metal
// Observed: exit status 0. Metal gets `_slang_matrixCompMult(...)`, WGSL gets
//           `mat2x2<f32>(a_0[0] * b_0[0], a_0[1] * b_0[1])`. With o = 1 2 3 4, Metal gives c[0][0] = 2, c[1][1] = 64.
RWStructuredBuffer<float> o;
[numthreads(1,1,1)] void computeMain() { float2x2 a = float2x2(o[0], o[1], o[2], o[3]); float2x2 b = float2x2(2, 4, 8, 16); float2x2 c = a * b; o[0] = c[0][0]; o[1] = c[1][1]; }

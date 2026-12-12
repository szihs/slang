// Metal and WGSL reject matrix / matrix; the spec says every binary operator is element-wise.
// Run:      slangc F92-matrix-division-metal-wgsl.slang -target metal -entry computeMain -stage compute -o x.metal
// Observed: error E56102 "division by matrix not supported"; the same with -target wgsl. -target glsl,
//           hlsl and spirv compile. The check is deliberate (slang-ir-legalize-binary-operator.cpp),
//           and no document mentions it.
// Spec:     types-vector-and-matrix.md:151 "When applying a binary operator, it is applied element-wise."
// Mac debug build at 986e2f3d82 and Linux release build at ea72807df1.
RWStructuredBuffer<float> o;
[numthreads(1,1,1)] void computeMain() { float2x2 a = float2x2(o[0], o[1], o[2], o[3]); float2x2 b = float2x2(2, 4, 8, 16); float2x2 c = a / b; o[0] = c[0][0]; o[1] = c[1][1]; }

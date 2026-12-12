// WGSL: matrix / scalar is rewritten to matrix * (1.0 / scalar), under every -fp-mode.
// Run:      slangc F46-wgsl-matrix-divided-by-scalar.slang -target wgsl -stage compute -entry main -fp-mode precise
// Expected: a division per element (HLSL output keeps `/`)
// Observed: `mat2x2<f32>(...) * (1.0f / inF_0[i32(0)])` under precise, default and fast.
// Why it matters: 5/3 = 0x3FD55555 but 5*(1/3) = 0x3FD55556 (Slang.Float.Counter.div_vs_mul_recip);
//           minSub/minSub = 1 but minSub*(1/minSub) = inf (div_vs_mul_recip_overflow).
// Cause:    slang-ir-legalize-binary-operator.cpp:101-116, :193. Not run on a WGSL implementation.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1 (GCC 13.3, CUDA 12.9, GTX 1650).
// Not a regression test yet.

RWStructuredBuffer<float2x2> outM;
RWStructuredBuffer<float> inF;
[numthreads(1,1,1)]
void main()
{
    float2x2 m = outM[0];
    outM[1] = m / inF[0];
}

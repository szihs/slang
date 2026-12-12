// WGSL: half NaN and infinity constants are written as the undeclared names nanh / infh.
// Run:      slangc F47-wgsl-half-nan-inf-literal.slang -target wgsl -stage compute -entry main
// Observed: `outH_0[i32(0)] = nanh;` and `outH_0[i32(1)] = infh;` (float uses _slang_getNan()).
// Cause:    slang-emit-wgsl.cpp:1212-1217 has no special-value branch for half. tint is not installed
//           on either machine, so the WGSL compile error itself was not observed. Public issue #13672.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1 (GCC 13.3, CUDA 12.9, GTX 1650).
// Not a regression test yet.

RWStructuredBuffer<half> outH;
[numthreads(1,1,1)]
void main()
{
    outH[0] = half(bit_cast<float>(0x7fc00000u));
    outH[1] = half(bit_cast<float>(0x7f800000u));
}

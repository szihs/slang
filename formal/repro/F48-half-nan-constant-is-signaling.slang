// A half NaN constant is narrowed to the signaling NaN 0x7C01; a run-time conversion gives a quiet NaN.
// Run:      slangc F48-half-nan-constant-is-signaling.slang -target spirv-asm -stage compute -entry main
// Observed: `OpConstant %half 0x1.004p+16` (bits 0x7C01) for the constant; OpFConvert for the run-time value.
// Cause:    FloatToHalf, slang-math.h:255 (`| (fraction != 0)`). Public issue #14386.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1 (GCC 13.3, CUDA 12.9, GTX 1650).
// Not a regression test yet.

RWStructuredBuffer<half> outH;
RWStructuredBuffer<float> inF;
[numthreads(1,1,1)]
void main() { outH[0] = half(0.0f / 0.0f); outH[1] = half(inF[0]); }

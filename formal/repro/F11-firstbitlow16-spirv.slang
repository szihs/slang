// SPIR-V firstbitlow on a 16-bit value is invalid SPIR-V.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc F11-firstbitlow16-spirv.slang -target spirv-asm -entry computeMain -stage compute -o x.spvasm
// Observed: Validator: GLSL.std.450 FindILsb: expected all operands to have the same bit width as Result Type.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<int> gIn;
RWStructuredBuffer<uint> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    int16_t a = int16_t(gIn[0]);
    gOut[0] = firstbitlow(a);
}

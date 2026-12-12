// SPIR-V bitfieldExtract on int16_t stored directly is invalid SPIR-V.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc F12-bitfield16-store-spirv.slang -target spirv-asm -entry computeMain -stage compute -o x.spvasm
// Observed: Validator: OpStore Pointer type does not match Object type.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<int16_t> gIn;
RWStructuredBuffer<int16_t> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    gOut[0] = bitfieldExtract(gIn[0], 2, 5);
}

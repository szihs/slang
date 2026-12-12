// countbits on int16_t on SPIR-V sign-extends before counting.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc F08-countbits-int16-spirv.slang -target spirv-asm -entry computeMain -stage compute -o x.spvasm
// Observed: Emits OpSConvert to 32 bits then OpBitCount. On a GTX 1650: int16_t(-1) gives 32, int16_t(-32768) gives 17.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<int> gIn;
RWStructuredBuffer<uint> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    int16_t a = int16_t(gIn[0]);
    gOut[0] = countbits(a);
}

// SPIR-V bitfieldInsert into the sign bit of an int8_t.
// Run:      slangc F12-bitfield8-signbit-spirv.slang -target spirv-asm -entry computeMain -stage compute -o x.spvasm
// Observed: 32-bit OpBitFieldInsert with no narrowing: 128 where -128 is correct (GTX 1650 returns 128).
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<int> gIn;
RWStructuredBuffer<int> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    int8_t base = int8_t(gIn[0]);
    int8_t ins = int8_t(gIn[1]);
    gOut[0] = int(bitfieldInsert(base, ins, 7, 1));
}

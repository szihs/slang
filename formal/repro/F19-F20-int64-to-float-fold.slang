// SCCP folds uint64_t to float as if signed, and int64_t to float through double.
// Run:      slangc F19-F20-int64-to-float-fold.slang -target spirv-asm -entry computeMain -stage compute -o x.spvasm   (also -target hlsl)
// Observed: float(0xFFFFFFFFFFFFFFFFull) folds to -1. 2^60+2^36+1 folds to 2^60; one rounding gives 2^60+2^37.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<float> outF;
RWStructuredBuffer<uint64_t> inU;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    uint64_t x = 0xFFFFFFFFFFFFFFFFull;
    outF[0] = float(x);                 // folded
    outF[1] = float(inU[0]);            // run time
    int64_t z = 0x1000001000000001ll;   // 2^60 + 2^36 + 1
    outF[2] = float(z);                 // folded
}

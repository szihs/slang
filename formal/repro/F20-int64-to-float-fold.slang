// int64_t to float: the constant fold rounds two times (first to double, then to float).
// Run:      slangc F20-int64-to-float-fold.slang -target hlsl -entry computeMain -stage compute -o x.hlsl   (also -target spirv-asm)
// Expected: outF[0] = 2^60 + 2^37 = 1152921642045800448 (one rounding). Observed on dc29aa6389: 2^60 = 1.15292150460684698e+18.

RWStructuredBuffer<float> outF;
RWStructuredBuffer<int64_t> inI;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    int64_t z = 0x1000001000000001ll;   // 2^60 + 2^36 + 1
    outF[0] = float(z);                 // the compiler folds this conversion
    outF[1] = float(inI[0]);            // the GPU converts this one at run time
}

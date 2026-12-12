// double to half folds through float.
// Run:      slangc F21-double-to-half-fold.slang -target hlsl -entry computeMain -stage compute -o x.hlsl
// Observed: 1+2^-11+2^-40 folds to 1.0; one rounding gives 1.0009765625.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<float> outF;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    double d = 1.00048828125090949470177292823791504;   // 1 + 2^-11 + 2^-40
    half h = half(d);
    outF[0] = float(h);
}

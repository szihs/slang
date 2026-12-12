// bitfieldExtract(x, 0, 32) and bitfieldInsert(b, i, 0, 32) through the C-like emitter.
// Run:      slangc F13-bitfield-full-width.slang -target hlsl -entry computeMain -stage compute -o x.hlsl   (also -target cpp, cuda, wgsl)
// Observed: Emits (uint(1)<<32U)-uint(1). CPU: extract 0, insert b. DXC folds to the same. SPIR-V and GLSL are correct.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<uint> gIn;
RWStructuredBuffer<uint> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    gOut[0] = bitfieldExtract(gIn[0], 0, 32);
    gOut[1] = bitfieldInsert(gIn[1], gIn[2], 0, 32);
}

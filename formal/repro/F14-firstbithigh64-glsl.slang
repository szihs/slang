// GLSL target: firstbithigh(uint64_t) emits GLSL that glslang rejects.
// Run:      slangc F14-firstbithigh64-glsl.slang -target glsl -entry computeMain -stage compute -o x.glsl && glslangValidator -S comp x.glsl
// Observed: glslang: cannot convert from int64_t to uint.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<uint64_t> gIn;
RWStructuredBuffer<uint> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    gOut[0] = firstbithigh(gIn[0]);
}

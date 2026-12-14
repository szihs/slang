// GLSL target: firstbithigh(uint64_t) emits GLSL that glslang rejects.
// Run:      slangc F14-firstbithigh64-glsl.slang -target glsl -entry computeMain -stage compute -o x.glsl && glslangValidator -S comp x.glsl
// Observed: glslang: cannot convert from int64_t to uint.
// Fixed upstream by commit 7109e585fa: with upstream master at 810bb79500 the GLSL output splits the
//           64-bit value into two halves, and glslangValidator accepts it. The check now guards this fix.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<uint64_t> gIn;
RWStructuredBuffer<uint> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    gOut[0] = firstbithigh(gIn[0]);
}

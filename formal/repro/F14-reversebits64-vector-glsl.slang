// GLSL target: vector reversebits on uint64_t emits GLSL that glslang rejects.
// Run:      slangc F14-reversebits64-vector-glsl.slang -target glsl -entry computeMain -stage compute -o x.glsl && glslangValidator -S comp x.glsl
// Observed: glslang: no matching overloaded function found.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

RWStructuredBuffer<uint64_t> gIn;
RWStructuredBuffer<uint64_t> gOut;
[shader("compute")] [numthreads(1,1,1)]
void computeMain()
{
    vector<uint64_t, 2> v = vector<uint64_t, 2>(gIn[0], gIn[1]);
    vector<uint64_t, 2> r = reversebits(v);
    gOut[0] = r.x; gOut[1] = r.y;
}

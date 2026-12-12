// GLSL target: a `switch` on a 64-bit enum value. glslang rejects the `case` labels.
// Run:      slangc F98-glsl-switch-64-bit.slang -target glsl -entry computeMain -stage compute -o x64.glsl
//           glslangValidator -S comp -V x64.glsl -o x64.spv
// Expected: glslang accepts the GLSL text, as it accepts the control F98-glsl-switch-32-bit-control.slang.
RWStructuredBuffer<int> outBuf;
enum W : uint64_t { P, Q }
[numthreads(1, 1, 1)]
void computeMain()
{
    W w = W(outBuf[0]);
    int r = -1;
    switch (w) { case W.P: r = 0; break; case W.Q: r = 1; break; default: r = 2; break; }
    outBuf[2] = r;
}

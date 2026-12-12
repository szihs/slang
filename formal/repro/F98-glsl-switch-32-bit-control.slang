// Control for F98: the same `switch` statements with 32-bit types. glslang accepts the GLSL text.
// Run:      slangc F98-glsl-switch-32-bit-control.slang -target glsl -entry computeMain -stage compute -o x32.glsl
//           glslangValidator -S comp -V x32.glsl -o x32.spv
RWStructuredBuffer<int> outBuf;
enum E : uint { A, B, C }
[numthreads(1, 1, 1)]
void computeMain()
{
    E e = E(outBuf[0]);
    int r = -1;
    switch (e) { case E.A: r = 0; break; case E.B: r = 1; break; default: r = 2; break; }
    int h = int(outBuf[1]);
    switch (h) { case 1: r += 10; break; default: break; }
    outBuf[2] = r;
}

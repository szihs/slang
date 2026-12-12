// GLSL target: `switch` on an 8-, 16- or 64-bit value is emitted as written, and glslang rejects it.
// Run:      slangc F98-glsl-switch-on-narrow-or-wide-integer.slang -target glsl -entry computeMain -stage compute -o x.glsl
//           glslangValidator -S comp -V x.glsl -o x.spv
// Observed: slangc exit 0; the text has `switch(uint8_t(outBuf_0._data[uint(0)]))` and
//           `switch(int16_t(outBuf_0._data[uint(1)]))`; glslang: "'switch' : condition must be a
//           scalar integer expression". -target spirv for the same file validates.
//           Same on the Linux release build and on the July build.
RWStructuredBuffer<int> outBuf;
enum E : uint8_t { A, B, C }
[numthreads(1, 1, 1)]
void computeMain()
{
    E e = E(outBuf[0]);
    int r = -1;
    switch (e) { case E.A: r = 0; break; case E.B: r = 1; break; default: r = 2; break; }
    int16_t h = int16_t(outBuf[1]);
    switch (h) { case 1: r += 10; break; default: break; }
    outBuf[2] = r;
}

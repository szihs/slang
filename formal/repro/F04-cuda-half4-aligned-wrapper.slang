// CUDA: loadAligned<16> of a 12-byte struct goes through a 16-byte __align__(16) wrapper struct.
// Run:      slangc F04-cuda-half4-aligned-wrapper.slang -target cuda -entry computeMain -stage compute -line-directive-mode none -o x.cu
// Observed: struct __align__(16) H_aligned16_0 { H_0 val_0; } and a read through it; sizeof(H) folds to 12.
//           Not run: no CUDA device.
// Upstream master dc29aa6389.
struct H { half4 a; float b; }
uniform H* gIn;
RWStructuredBuffer<float> gOut;
[shader("compute")][numthreads(1,1,1)]
void computeMain()
{
    H v = loadAligned<16>(gIn);
    gOut[0] = v.b;
    gOut[1] = float(sizeof(H));
}

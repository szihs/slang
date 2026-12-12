// Run: slangc <file> -target hlsl -entry computeMain -stage compute -o out.hlsl   (also glsl, metal, wgsl, cpp, spirv)
// Expected: compiles; fwd_diff(f)(2.0, diffPair(3.0, 1.0), 0).d == 0 (k = 0: a[0] stays 1.0).
// The trigger is the no_diff parameter p0 as an element, with the assignment under the branch.
[Differentiable] float f(no_diff float p0, float p1, int k)
{
    float a[2] = { 1.0, p0 };
    if (k > 0)
        a[0] = p1;
    return a[0];
}
RWStructuredBuffer<float> outBuf;
[numthreads(1,1,1)] void computeMain() { let r = fwd_diff(f)(2.0, diffPair(3.0, 1.0), 0); outBuf[0] = r.d; }

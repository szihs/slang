// bwd_diff of a `while` loop that contains `continue` stops the compiler.
// Run:      slangc <file> -target hlsl -entry main -stage compute -o out.hlsl     (also cpp, spirv)
// Observed: slangc ends with a segmentation fault (exit status 139) and no message, on the debug
//           build, with SLANG_ASSERT=release-assert-only, and on the release build.  (dc29aa6389)
//           A debugger shows a stack overflow in CFGNormalizationPass::getNormalizedRegionEndpoint.
// Expected: the program compiles; d/dx of x^2 at x = 2 (n = 3) is 4.
// Controls that compile: the same body in a `for` loop or in a `do ... while` loop, and fwd_diff.
[Differentiable]
float f(float x, int n)
{
    float r = 1.0;
    int k = 0;
    [MaxIters(2)] while (k < 2) { k = k + 1; if (n < 0) continue; r = r * x; }
    return r;
}
[shader("compute")][numthreads(1,1,1)] void main(uniform RWStructuredBuffer<float> o) { var p = diffPair(2.0); bwd_diff(f)(p, 3, 1.0); o[0]=p.d; }

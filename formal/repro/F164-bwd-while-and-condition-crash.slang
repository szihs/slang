// bwd_diff of a `while` loop whose condition uses the short-circuit operator `&&` stops the compiler.
// Run:      slangc <file> -target hlsl -entry main -stage compute -o out.hlsl     (also cpp, spirv)
// Observed: debug build: error E99997, assert failure slang-list.h(467): idx >= 0 && idx < m_count.
//           Release build, and debug build with SLANG_ASSERT=release-assert-only: slangc ends with a
//           segmentation fault (exit status 139) and no message.            (dc29aa6389)
// Expected: the program compiles; d/dx of x^2 at x = 2 (n = 3) is 4.
// Controls that compile: `for (int k = 0; k < 2 && n > 0; k++)`, `do {} while (k < 2 && n > 0)`,
// the operator `&` in the condition, and fwd_diff of the same function.
[Differentiable]
float f(float x, int n)
{
    float r = 1.0;
    int k = 0;
    [MaxIters(2)] while (k < 2 && n > 0) { k = k + 1; r = r * x; }
    return r;
}
[shader("compute")][numthreads(1,1,1)] void main(uniform RWStructuredBuffer<float> o) { var p = diffPair(2.0); bwd_diff(f)(p, 3, 1.0); o[0]=p.d; }

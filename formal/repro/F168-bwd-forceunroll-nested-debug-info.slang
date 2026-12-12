// With -g, bwd_diff of a [ForceUnroll] loop that holds two nested loops, where the innermost body
// breaks on a test of the unrolled counter, stops with an internal error.
// Run:      slangc <file> -target cpp -entry cs -stage compute -g -o out.cpp      (also hlsl, spirv)
// Observed: error E99997 "unexpected: Unhandled control flow inst", exit status 3, also with
//           SLANG_ASSERT=release-assert-only and on the release build.       (dc29aa6389)
// Expected: the same output as without -g. Without -g the program compiles.
[Differentiable]
float f(float x, int n)
{
    float r = x;
    [ForceUnroll] for (int i = 0; i < 1; i++)
    {
        [MaxIters(1)] for (int j = 0; j < (i + 1); j++)
        {
            [MaxIters(1)] for (int l = 0; l < (j + 1); l++) { if (i <= 2) break; r = x; }
        }
    }
    return r;
}
RWStructuredBuffer<float> o;
[numthreads(1,1,1)] void cs() { var p = diffPair(1.0); bwd_diff(f)(p, int(o[2]), 1.0); o[1] = p.d; }

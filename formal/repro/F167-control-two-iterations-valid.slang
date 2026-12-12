// Control for F167: the same loop with the bound `k < 2`. The loop can run two times, so the
// compiler keeps a real loop with a back edge, and the SPIR-V is valid.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc <file> -target spirv -entry computeMain -stage compute -o out.spv
// Observed: exit status 0, no validation error.                                  (dc29aa6389)
RWStructuredBuffer<int> o;
int f(int x, int n)
{
    int r = x; int k = 0;
    do { k = k + 1; r = r * x; if (n <= 3) break; } while ((k < 2) && (r < 7));
    return r;
}
[numthreads(1,1,1)] void computeMain() { o[0] = f(o[1], o[2]); }

// The loop of F167 with the condition `false`: the `&&` is not necessary. The loop runs one time.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc <file> -target spirv -entry computeMain -stage compute -o out.spv
// Observed: "block ... exits the selection headed by ..., but not via a structured exit", then E99999. (dc29aa6389)
// Expected: valid SPIR-V. Without the `break`, the SPIR-V is valid.
RWStructuredBuffer<int> o;
int f(int x, int n)
{
    int r = x;
    do { r = r * x; if (n <= 3) break; } while (false);
    return r;
}
[numthreads(1,1,1)] void computeMain() { o[0] = f(o[1], o[2]); }

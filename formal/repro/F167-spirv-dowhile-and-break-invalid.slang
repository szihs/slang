// A do-while loop that runs one time (the compiler can calculate that its condition is false
// after the first iteration) and has a conditional `break` in its body gives SPIR-V that the
// validator rejects. No automatic differentiation is involved.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc <file> -target spirv -entry computeMain -stage compute -o out.spv
// Observed: "error: line 64: block <ID> '29[%29]' exits the selection headed by <ID> '27[%27]', but
//           not via a structured exit", then internal error E99999.          (dc29aa6389, both builds)
// Expected: valid SPIR-V. The HLSL, GLSL, WGSL and Metal targets compile the program.
// Controls that are valid: the same loop without the `break`, or with the condition `k < 2`,
// `r < 7` or `(k < n) && (r < 7)`. The conditions `k < 1` and `false` give the same error.
RWStructuredBuffer<int> o;
int f(int x, int n)
{
    int r = x; int k = 0;
    do { k = k + 1; r = r * x; if (n <= 3) break; } while ((k < 1) && (r < 7));
    return r;
}
[numthreads(1,1,1)] void computeMain() { o[0] = f(o[1], o[2]); }

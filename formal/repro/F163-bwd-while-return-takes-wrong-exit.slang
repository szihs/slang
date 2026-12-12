// bwd_diff of a `while (cond)` loop with a conditional `return` in its body gives the adjoint to
// the `return` after the loop, not to the `return` that ran.
// f(x0, x1, n) returns x1 + x1 in the first iteration (n > 0). df/dx0 = 0, df/dx1 = 2.
// Run:      slangi <file>      (also: slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include && ./x.exe)
// Observed: "bwd 1.000000", " 1.000000", then "fwd 0.000000", " 2.000000" (dc29aa6389, both builds).
//           The bwd result is the gradient of the last statement `return r + x1`.
// Expected: "bwd 0.000000", " 2.000000", the same as the fwd result.
// Controls that are correct: the same body in a `for` loop, in `while (true)` with `if (..) break`,
// or with a `return` that is not conditional.
[noinline] void emit(float v) { printf("%f\n", v); }
[Differentiable]
float f(float x0, float x1, int n)
{
    float r = x0;
    [MaxIters(3)] while (r < 3.0) { r = r + x0; if (n > 0) return x1 + x1; }
    return r + x1;
}
export __extern_cpp int main()
{
    var p0 = diffPair(2.0);
    var p1 = diffPair(-1.0);
    bwd_diff(f)(p0, p1, 4, 1.0);
    printf("bwd "); emit(p0.d); printf(" "); emit(p1.d);
    printf("fwd "); emit(fwd_diff(f)(diffPair(2.0, 1.0), diffPair(-1.0, 0.0), 4).d);
    printf(" "); emit(fwd_diff(f)(diffPair(2.0, 0.0), diffPair(-1.0, 1.0), 4).d);
    return 0;
}

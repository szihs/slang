// bwd_diff of a `while (cond)` loop that ends through a `break` at the end of its body does one
// iteration too few in the backward sweep.
// f(x, n) = 1 + n*x for n = 3 (the loop adds x three times, then breaks). df/dx = 3.
// Run:      slangi <file>      (also: slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include && ./x.exe)
// Observed: "bwd 2.000000", "fwd 3.000000" (dc29aa6389, debug build for macOS and release build for Linux).
// Expected: "bwd 3.000000", "fwd 3.000000".
// Controls that are correct: the same loop as `while (true)`, as a `for` loop, or with the `break`
// test at the top of the body. For each n from 1 to 5 the loop ends through the `break`, and bwd
// prints n - 1 (0 for n = 1). The value of [MaxIters] does not change the result.
[noinline] void emit(float v) { printf("%f\n", v); }
[Differentiable]
float f(float x, int n)
{
    float r = 1.0;
    int k = 0;
    [MaxIters(4)] while (k < 5) { k = k + 1; r = r + x; if (k >= n) break; }
    return r;
}
export __extern_cpp int main()
{
    var p = diffPair(2.0);
    bwd_diff(f)(p, 3, 1.0);
    printf("bwd "); emit(p.d);
    printf("fwd "); emit(fwd_diff(f)(diffPair(2.0, 1.0), 3).d);
    return 0;
}

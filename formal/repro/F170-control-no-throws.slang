// Control for F170: the same program without `throws`, `throw`, `try` and `catch`.
// Run:      slangi <file>        (also: slangc <file> -target exe -o x.exe)
// Observed: prints 4.000000, the derivative of x * x at x = 2.0.                  (dc29aa6389)
[noinline] void emit(float v) { printf("%f\n", v); }
[Differentiable] float g(float x) { return x * x; }
[Differentiable] float f(float x, int n) { float r = 0.0; r = g(x); return r; }
export __extern_cpp int main()
{
    var p = diffPair(2.0); bwd_diff(f)(p, 3, 1.0); emit(p.d);
    return 0;
}

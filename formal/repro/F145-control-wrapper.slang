// Control for F145: the same second derivative through a wrapper function compiles and is correct.
// slangi F145-control-wrapper.slang
// df(x) = d/dx (x*x*x) = 3x^2. At x = 2: bwd_diff(df) gives d df/dx = 6x = 12. Prints "12.000000".
[Differentiable]
float f(float x) { return x * x * x; }
[Differentiable]
float df(float x) { return fwd_diff(f)(diffPair(x, 1.0)).d; }
void main()
{
    var p = diffPair(2.0);
    bwd_diff(df)(p, 1.0);
    printf("%f\n", p.d);
}

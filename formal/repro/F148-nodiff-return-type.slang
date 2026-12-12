// R4: a `no_diff` result type (guide 07-autodiff.md:687-698) on a [Differentiable] function makes
// every return statement a type error.
// Run: slangc F148-nodiff-return-type.slang -target exe -o r4.exe -Xgenericcpp -I<repo>/include
// Observed: error[E30019] "expected an expression of type 'no_diff float', got 'float'" at
// `return a;` (also for a literal, for detach(...), for a no_diff parameter).
// Without [Differentiable] the same declaration works (tests/bugs/gh-6632.slang).
[Differentiable]
no_diff float myFunc(no_diff float a, float x, out float y) { y = a * x * x; return a; }
export __extern_cpp int main()
{
    DifferentialPair<float> y;
    float r = fwd_diff(myFunc)(3.0, diffPair(2.0, 1.0), y);
    printf("%f %f %f\n", r, y.p, y.d);
    return 0;
}

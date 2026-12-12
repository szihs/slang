// R7: a lambda that captures a derivative-carrying value, called inside a [Differentiable]
// function: the derivative through the capture is dropped with only a warning.
// Run: slangc F147-lambda-capture-derivative-dropped.slang -target exe -o r7.exe -Xgenericcpp -I<repo>/include && ./r7.exe
// Observed: warning[E31159] "no derivative for member on non-differentiable struct", prints "6 0".
// Expected: w(x) = 2x, so the derivative is 2 at dx = 1; or an error, as for a direct call of a
// non-differentiable function with a derivative-carrying argument (E41022, guide :814).
[Differentiable]
float w(float x) { let f = (float y) => y * x; return f(2.0); }
export __extern_cpp int main()
{
    let r = fwd_diff(w)(diffPair(3.0, 1.0));
    printf("%f %f\n", r.p, r.d);
    return 0;
}

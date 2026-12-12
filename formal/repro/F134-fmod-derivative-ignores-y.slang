// The derivative of fmod(x, y) ignores y (diff.meta.slang:2285-2296): fmod(x, y) = x - y * trunc(x / y),
// so d/dy = -trunc(x / y). For fmod(7, 2.5) (= 2) d/dy = -2; the compiler gives 0 in both modes.
// slangc fmod-ignores-y.slang -target exe -o f.exe -Xgenericcpp -I<repo>/include && ./f.exe
// Expected: "2 -2 | 1 -2"; a central difference of the program's own fmod at y = 2.5 gives -2.
[Differentiable] float f(float x, float y) { return fmod(x, y); }
export __extern_cpp int main()
{
    let r = fwd_diff(f)(diffPair(7.0, 0.0), diffPair(2.5, 1.0));
    var px = diffPair(7.0); var py = diffPair(2.5); bwd_diff(f)(px, py, 1.0);
    float h = 1.0 / 256.0;
    printf("%g %g | %g %g | fd %g\n", r.p, r.d, px.d, py.d, (f(7.0, 2.5 + h) - f(7.0, 2.5 - h)) / (2.0 * h));
    return 0;
}

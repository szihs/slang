// Control for F137: with lo < hi and x above hi, the forward and the backward rule agree.
// slangc F137-control-clamp-ordered-bounds.slang -target exe -o cc.exe -Xgenericcpp -I<repo>/include && ./cc.exe
// clamp(2.5, 1, 2) = 2 = hi. Expected: "p 2  fwd(dlo=1)=0 fwd(dhi=1)=1  bwd: x 0 lo 0 hi 1"
[Differentiable] float f(float x, float lo, float hi) { return clamp(x, lo, hi); }
export __extern_cpp int main()
{
    let a = fwd_diff(f)(diffPair(2.5, 0.0), diffPair(1.0, 1.0), diffPair(2.0, 0.0));
    let b = fwd_diff(f)(diffPair(2.5, 0.0), diffPair(1.0, 0.0), diffPair(2.0, 1.0));
    var x = diffPair(2.5); var lo = diffPair(1.0); var hi = diffPair(2.0);
    bwd_diff(f)(x, lo, hi, 1.0);
    printf("p %g  fwd(dlo=1)=%g fwd(dhi=1)=%g  bwd: x %g lo %g hi %g\n", a.p, a.d, b.d, x.d, lo.d, hi.d);
    return 0;
}

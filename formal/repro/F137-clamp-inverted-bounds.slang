// clamp with lo > hi: forward and backward derivative disagree, and the forward one is not the
// derivative of the value. clamp(1.5, 2, 1) = min(max(1.5, 2), 1) = 1 = hi.
// Forward rule (diff.meta.slang:2507): x not in [lo, hi], x < lo -> dlo.  Backward (:2515-2518):
// x < lo -> dlo gets dOut, and x > hi -> dhi gets dOut as well.
// slangc clamp-inverted-bounds.slang -target exe -o c.exe -Xgenericcpp -I<repo>/include && ./c.exe
// Printed: "p 1  fwd(dlo=1)=1 fwd(dhi=1)=0  bwd: x 0 lo 1 hi 1".
// Expected from the value (= hi): fwd(dlo)=0, fwd(dhi)=1, bwd: x 0 lo 0 hi 1; and in any case
// the adjoint identity <dOut, fwd(v)> = <bwd(dOut), v> fails for v = (0, 1, 1): 1 vs 2.
[Differentiable] float f(float x, float lo, float hi) { return clamp(x, lo, hi); }
export __extern_cpp int main()
{
    let a = fwd_diff(f)(diffPair(1.5, 0.0), diffPair(2.0, 1.0), diffPair(1.0, 0.0));
    let b = fwd_diff(f)(diffPair(1.5, 0.0), diffPair(2.0, 0.0), diffPair(1.0, 1.0));
    var x = diffPair(1.5); var lo = diffPair(2.0); var hi = diffPair(1.0);
    bwd_diff(f)(x, lo, hi, 1.0);
    printf("p %g  fwd(dlo=1)=%g fwd(dhi=1)=%g  bwd: x %g lo %g hi %g\n", a.p, a.d, b.d, x.d, lo.d, hi.d);
    return 0;
}

// A bit cast round trip is the identity, but its derivative is silently 0, with no warning; a call
// to a non-differentiable function such as floor() is error E41022 instead. The differentiability
// check (slang-ir-check-differentiability.cpp) skips asuint because its result type is uint, and
// skips asfloat because the call has no differentiable parameter. Same for f16tof32(f32tof16(x)).
// Run: slangc F138-bitcast-derivative-silent-zero.slang -target exe -o b.exe -Xgenericcpp -I<repo>/include && ./b.exe
// Printed: "2.5 0 0 | 2.5 0 0"; mathematics: derivative 1 (the function is x).
[Differentiable] float f(float x) { return asfloat(asuint(x)); }
[Differentiable] float g(float x) { return f16tof32(f32tof16(x)); }
export __extern_cpp int main()
{
    let r = fwd_diff(f)(diffPair(2.5, 1.0)); var p = diffPair(2.5); bwd_diff(f)(p, 1.0);
    let s = fwd_diff(g)(diffPair(2.5, 1.0)); var q = diffPair(2.5); bwd_diff(g)(q, 1.0);
    printf("%g %g %g | %g %g %g\n", r.p, r.d, p.d, s.p, s.d, q.d);
    return 0;
}

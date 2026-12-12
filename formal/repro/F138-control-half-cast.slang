// Control for F138: the cast float(half(x)) gives the same value as f16tof32(f32tof16(x)), but derivative 1.
// slangc F138-control-half-cast.slang -target exe -o hc.exe -Xgenericcpp -I<repo>/include && ./hc.exe
// Expected: "2.5 1 1"
[Differentiable] float g(float x) { return float(half(x)); }
export __extern_cpp int main()
{
    let s = fwd_diff(g)(diffPair(2.5, 1.0)); var q = diffPair(2.5); bwd_diff(g)(q, 1.0);
    printf("%g %g %g\n", s.p, s.d, q.d);
    return 0;
}

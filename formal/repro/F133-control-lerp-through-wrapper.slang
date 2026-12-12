// Control for F133: the same lerp, called through a user function, keeps the value part of s.
// slangc F133-control-lerp-through-wrapper.slang -target exe -o lc.exe -Xgenericcpp -I<repo>/include && ./lc.exe
// Expected: "s.p = 0.25  (x.d 0.75 y.d 0.25 s.d 4)"
[Differentiable] float L(float x, float y, float s) { return lerp(x, y, s); }
export __extern_cpp int main()
{
    var x = diffPair(1.0f); var y = diffPair(5.0f); var s = diffPair(0.25f);
    bwd_diff(L)(x, y, s, 1.0f);
    printf("s.p = %g  (x.d %g y.d %g s.d %g)\n", s.p, x.d, y.d, s.d);
    return 0;
}

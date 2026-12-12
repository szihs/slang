// bwd_diff(lerp) overwrites the primal of the third argument with the second argument's primal
// (diff.meta.slang:2494 `dps = diffPair(dpy.p, ...)`). The user guide (07-autodiff.md:982) says a
// backward propagation function "will only write propagated derivative to p2.d and will not modify p2.p".
// slangc lerp-bwd-writes-primal.slang -target exe -o l.exe -Xgenericcpp -I<repo>/include && ./l.exe
// Expected: "s.p = 0.25"; printed: "s.p = 5".
export __extern_cpp int main()
{
    var x = diffPair(1.0f); var y = diffPair(5.0f); var s = diffPair(0.25f);
    bwd_diff(lerp)(x, y, s, 1.0f);
    printf("s.p = %g  (x.d %g y.d %g s.d %g)\n", s.p, x.d, y.d, s.d);
    return 0;
}

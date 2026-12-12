// Control for F136: the same structure as smoothstep in the core module, in user code.
// A function with a primal substitute is differentiable when the substitute has [Differentiable].
// slangc F136-control-primal-substitute-differentiable.slang -target exe -o sc.exe -Xgenericcpp -I<repo>/include && ./sc.exe
// Expected: "0.28125". Without [Differentiable] on myss_impl: error[E41022].
float myss(float a, float b, float x) { return 0.0; }
[PrimalSubstituteOf(myss)] [Differentiable]
float myss_impl(float a, float b, float x)
{
    let t = saturate((x - a) / (b - a));
    return t * t * (3.0 - 2.0 * t);
}
[Differentiable] float f(float x) { return myss(0.0, 4.0, x); }
export __extern_cpp int main()
{
    printf("%g\n", fwd_diff(f)(diffPair(1.0, 1.0)).d);
    return 0;
}

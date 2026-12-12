// R1: a function with only [BackwardDerivative] is called from a [Differentiable] function;
// fwd_diff of the caller gives derivative 0 without any message.
// Run: slangi F144-bwd-only-custom-derivative-fwd-zero.slang
//  and: slangc F144-bwd-only-custom-derivative-fwd-zero.slang -target exe -o r1.exe -Xgenericcpp -I<repo>/include && ./r1.exe
// (both need DYLD_LIBRARY_PATH=<repo>/build/Debug/lib)
// Expected: the derivative of use(x) = 2*mysin(x) at x = 1 with dx = 1, either from the body
// (2*(1 - x*x/2) = 1) or an error like the one fwd_diff(mysin) gives directly (E30027).
// Observed: "1.666667 0.000000".
void mysin_bwd(inout DifferentialPair<float> dpx, float dresult)
{
    dpx = DifferentialPair<float>(dpx.p, 100.0 * dresult);
}
[BackwardDerivative(mysin_bwd)]
float mysin(float x) { return x - x*x*x/6.0; }
[Differentiable]
float use(float x) { return 2.0 * mysin(x); }
export __extern_cpp int main()
{
    let r = fwd_diff(use)(diffPair(1.0, 1.0));
    printf("%f %f\n", r.p, r.d);
    var p = diffPair(1.0);
    bwd_diff(use)(p, 1.0);
    printf("%f\n", p.d);           // 200: the user derivative is used in reverse mode
    return 0;
}

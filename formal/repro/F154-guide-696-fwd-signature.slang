// R5: guide 07-autodiff.md:696 gives the forward derivative of myFunc(no_diff float a, float x, out float y)
// as (float a, DifferentialPair<float> x), without y; :920 says out parameters stay. The compiler follows :920.
// Run: slangi F154-guide-696-fwd-signature.slang   Observed: E39999 not enough arguments.
[Differentiable]
float myFunc(no_diff float a, float x, out float y) { y = a * x * x; return a + x; }
export __extern_cpp int main()
{
    let r = fwd_diff(myFunc)(3.0, diffPair(2.0, 1.0));   // the guide's argument list
    printf("%f %f\n", r.p, r.d);
    return 0;
}

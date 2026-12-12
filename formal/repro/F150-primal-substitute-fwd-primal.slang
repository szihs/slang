// R8: with [PrimalSubstitute(ref)], fwd_diff(...).p is computed from the substitute, not from the
// function. guide 07-autodiff.md:135: forward mode "also computes the regular (or 'primal') output
// value"; :657-658: the standard call uses the original, the substitute is used "during backprop".
// decorators.md:92: the substitute replaces the function "before proceeding with derivative
// synthesis". Run: slangi F150-primal-substitute-fwd-primal.slang
// Observed: "2000" for use(3), then "18 12" for fwd_diff(use) (primal 18 = 2*ref(3)).
[PrimalSubstitute(f_ref)]
float f(float x) { return 1000.0; }
[Differentiable]
float f_ref(float x) { return x * x; }
[Differentiable]
float use(float x) { return 2.0 * f(x); }
void main()
{
    printf("%f\n", use(3.0));
    let r = fwd_diff(use)(diffPair(3.0, 1.0));
    printf("%f %f\n", r.p, r.d);
}

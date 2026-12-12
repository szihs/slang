// F144 boundary: fwd_diff applied directly to the function with only [BackwardDerivative] is an error.
// slangi F144-fwd-diff-direct-error.slang -> error[E30027]: 'fwd_diff' is not a member of 'mysin'.
void mysin_bwd(inout DifferentialPair<float> dpx, float dresult)
{
    dpx = DifferentialPair<float>(dpx.p, 100.0 * dresult);
}
[BackwardDerivative(mysin_bwd)]
float mysin(float x) { return x - x*x*x/6.0; }
void main()
{
    let r = fwd_diff(mysin)(diffPair(1.0, 1.0));
    printf("%f\n", r.d);
}

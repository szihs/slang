// Control for F144: the same fwd-only function in a [ForwardDifferentiable] caller. Prints "200.000000".
// slangi F144-control-fwd-only-forwarddifferentiable-caller.slang
DifferentialPair<float> mysin_fwd(DifferentialPair<float> dpx)
{
    return DifferentialPair<float>(dpx.p, 100.0 * dpx.d);
}
[ForwardDerivative(mysin_fwd)]
float mysin(float x) { return x - x*x*x/6.0; }
[ForwardDifferentiable]
float use(float x) { return 2.0 * mysin(x); }
void main()
{
    let r = fwd_diff(use)(diffPair(1.0, 1.0));
    printf("%f\n", r.d);           // 200
}

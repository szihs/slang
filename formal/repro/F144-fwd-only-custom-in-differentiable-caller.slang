// guide :439: "Any uses of sin() in a [Differentiable] will automatically use the sin_fwd implementation"
DifferentialPair<float> mysin_fwd(DifferentialPair<float> dpx)
{
    return DifferentialPair<float>(dpx.p, 100.0 * dpx.d);
}
[ForwardDerivative(mysin_fwd)]
float mysin(float x) { return x - x*x*x/6.0; }
[Differentiable]
float use(float x) { return 2.0 * mysin(x); }
void main()
{
    let r = fwd_diff(use)(diffPair(1.0, 1.0));
    printf("%f\n", r.d);           // 200
}

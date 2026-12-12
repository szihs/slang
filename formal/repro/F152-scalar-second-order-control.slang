// Run: slangi F152-scalar-second-order-control.slang
// Control for F152: the same second-order call with a float result prints 4 4 4 2.
[Differentiable] float g(float x) { return x * x; }
void main()
{
    let r2 = fwd_diff(fwd_diff(g))(diffPair(diffPair(2.0, 1.0), diffPair(1.0, 0.0)));
    printf("%f %f %f %f\n", r2.p.p, r2.p.d, r2.d.p, r2.d.d);
}

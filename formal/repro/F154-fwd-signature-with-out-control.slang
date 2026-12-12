// Run: slangi F154-fwd-signature-with-out-control.slang
// Control for F154: the forward derivative keeps `out float y` as `out DifferentialPair<float>`. Prints 5 1 12 12.
[Differentiable]
float myFunc(no_diff float a, float x, out float y) { y = a * x * x; return a + x; }
void main()
{
    DifferentialPair<float> y;
    let r = fwd_diff(myFunc)(3.0, diffPair(2.0, 1.0), y);
    printf("%f %f %f %f\n", r.p, r.d, y.p, y.d);
}

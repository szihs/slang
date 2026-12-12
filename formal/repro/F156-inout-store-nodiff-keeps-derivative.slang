// Run: slangi <file>   (the same values with -target exe)
// Expected (07-autodiff.md:918-920 fwd inout, :949 bwd inout): c1 overwrites x with a constant, so
// x.d must become 0 in fwd_diff and the incoming x.d must not reach the input in bwd_diff.
// Expected output: "fwd 5 0 / bwd 0".  Observed: "fwd 5 1 / bwd 1".
[Differentiable] void c1(inout float x) { x = 5.0; }
void main()
{
    var a = diffPair(2.0, 1.0);
    fwd_diff(c1)(a);
    printf("fwd %f %f\n", a.p, a.d);
    var b = diffPair(2.0, 1.0);
    bwd_diff(c1)(b);
    printf("bwd %f\n", b.d);
}

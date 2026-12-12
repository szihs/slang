// Run: slangi <file>
// pw(x, 3) = x^3. At x = 2: value 8, derivative 3 x^2 = 12 in both modes.
// Expected "8 12 12" (or a diagnostic that recursion is not differentiable). Observed "8 4 4":
// the derivative of the recursive call pw(x, n-1) is dropped (4 = pw(2, 2), the value of that call).
// GPU targets reject recursion with E55201; cpp/exe abort with E99997 "circularity during codegen" (#14340).
[Differentiable] float pw(float x, int n) { if (n <= 0) return 1.0; return x * pw(x, n - 1); }
void main()
{
    let r = fwd_diff(pw)(diffPair(2.0, 1.0), 3);
    var p = diffPair(2.0);
    bwd_diff(pw)(p, 3, 1.0);
    printf("%f %f %f\n", r.p, r.d, p.d);
}

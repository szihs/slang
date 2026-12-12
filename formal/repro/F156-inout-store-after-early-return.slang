// Run: slangi <file>   (the same values with -target exe)
// D1 with an early return before the store: at x = 1 (> 0) y is overwritten with 1.0, so dy_out/dy_in = 0.
// At x = -1 the store is skipped, so dy_out/dy_in = 1. Expected "fwd 0 bwd 0 / fwd 1 bwd 1".
[Differentiable] float g(float x, inout float y) { if (x < 0.0) return 0.0; y = 1.0; return 0.0; }
void main()
{
    for (int i = 0; i < 2; i++)
    {
        float x = i == 0 ? 1.0 : -1.0;
        var a = diffPair(2.0, 1.0);
        fwd_diff(g)(diffPair(x, 0.0), a);
        var px = diffPair(x); var b = diffPair(2.0, 1.0);
        bwd_diff(g)(px, b, 0.0);
        printf("fwd %f bwd %f\n", a.d, b.d);
    }
}

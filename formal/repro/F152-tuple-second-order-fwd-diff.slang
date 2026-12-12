// Run: slangi F152-tuple-second-order-fwd-diff.slang
// Expected: 4 4 4 4 4 2 (one value per line). Observed: E30019 at r2.d.d._0, 'float.Differential' where 'float' is expected.
[Differentiable] Tuple<float, float> g(float x) { return makeTuple(x * x, 3.0 * x); }
[noinline] void emit(float v) { printf("%f\n", v); }
void main()
{
    let r1 = fwd_diff(g)(diffPair(2.0, 1.0));
    emit(r1.p._0); emit(r1.d._0);
    let r2 = fwd_diff(fwd_diff(g))(diffPair(diffPair(2.0, 1.0), diffPair(1.0, 0.0)));
    emit(r2.p.p._0); emit(r2.p.d._0); emit(r2.d.p._0); emit(r2.d.d._0);
}

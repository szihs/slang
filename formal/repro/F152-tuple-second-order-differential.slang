// R11: the Differential of DifferentialPair<Tuple<float,float>>.Differential has element type
// 'float.Differential', which is not reduced to float, so fwd_diff(fwd_diff(f)) of a function with a
// Tuple parameter gives values that cannot be read as float. The first level works.
// Run: slangi F152-tuple-second-order-differential.slang
// Observed: E30019 "expected an expression of type 'float', got 'float.Differential'" at b.d._0.
[noinline] void emit(float v) { printf("%f\n", v); }
void main()
{
    Tuple<float, float>.Differential a = makeTuple(1.0, 2.0);
    emit(a._0);
    DifferentialPair<Tuple<float, float>>.Differential b;
    b = diffPair(makeTuple(3.0, 4.0), makeTuple(5.0, 6.0));
    emit(b.p._0);
    emit(b.d._0);
}

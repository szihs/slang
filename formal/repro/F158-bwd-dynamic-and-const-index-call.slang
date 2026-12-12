// Run: slangi <file>   (the same values with -target exe)
// Expected: k=0 -> d p = (4, 0, 0); k=1 -> (3, 1, 0). Observed: k=0 -> (3, 0, 0); fwd_diff gives 4 (correct).
[Differentiable] float h0(float x) { return x * 3.0; }
[Differentiable] float f(float p[3], int k) { float t = h0(p[0]); return p[k] + t; }
[noinline] void emit(float v) { printf("%f\n", v); }
void main()
{
    float a[3] = { 2.0, 3.0, 4.0 }; float z[3] = { 0.0, 0.0, 0.0 };
    float e0[3] = { 1.0, 0.0, 0.0 };
    emit(fwd_diff(f)(diffPair(a, e0), 0).d);      // 4
    var p = diffPair(a, z); bwd_diff(f)(p, 0, 1.0);
    emit(p.d[0]); emit(p.d[1]); emit(p.d[2]);     // 4 0 0
    var q = diffPair(a, z); bwd_diff(f)(q, 1, 1.0);
    emit(q.d[0]); emit(q.d[1]); emit(q.d[2]);     // 3 1 0

}

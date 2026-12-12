// Run: slangi <file>
// Expected fwd: 18 15, bwd: 15. Observed on slangi: fwd .d = nan (reads an uninitialized differential of t).
[Differentiable] float h(float a, inout float b) { b = b * a; return a * b; }
[Differentiable] float f(float x) { float t = 3.0; float r = h(x, t); return r + t; }
[noinline] void emit(float v) { printf("%f\n", v); }
void main()
{
    let r = fwd_diff(f)(diffPair(2.0, 1.0));
    emit(r.p); emit(r.d);      // f = 3x^2 + 3x: 18, f' = 6x + 3 = 15
    var p = diffPair(2.0);
    bwd_diff(f)(p, 1.0);
    emit(p.d);                 // 15

}

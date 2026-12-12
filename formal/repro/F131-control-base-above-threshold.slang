// Control for F131: a base above 1e-6 gives the correct pow value and derivatives.
// slangc F131-control-base-above-threshold.slang -target exe -o pc.exe -Xgenericcpp -I<repo>/include && ./pc.exe
// Expected: pow(1e-5, 0.5) = 0.00316227766, d/dx = 0.5 / sqrt(1e-5) = 158.113883, d/dy = 0.00316 * ln(1e-5) = -0.0364071
[noinline] void emit(float v) { printf("%.9g\n", v); }
[Differentiable] float f(float x, float y) { return pow(x, y); }
export __extern_cpp int main()
{
    let c = fwd_diff(f)(diffPair(1e-5, 1.0), diffPair(0.5, 0.0)); emit(c.p); emit(c.d);
    var px = diffPair(1e-5); var py = diffPair(0.5); bwd_diff(f)(px, py, 1.0); emit(px.d); emit(py.d);
    return 0;
}

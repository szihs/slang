// fwd_diff(pow) returns primal 0 and derivative 0 whenever the base is below 1e-6
// (diff.meta.slang:2307-2310; the backward rule zeroes both adjoints, :2327-2331).
// slangc pow-small-base.slang -target exe -o p.exe -Xgenericcpp -I<repo>/include && ./p.exe
// Expected (C pow / mathematics), in the same order as printed:
//   pow(0,0): primal 1 (the program's own pow prints 1);  pow(0,1): d/dx = 1
//   pow(1e-7, 0.5): primal 3.16227766e-4, d/dx = 1581.1388, d/dy = 3.16e-4 * ln(1e-7) = -0.0050970
//   pow(5e-7, 2): primal 2.5e-13, d/dx = 1e-6
//   pow(-2, 2) on the host (C pow gives 4): fwd primal 4, d/dx = -4
[noinline] void emit(float v) { printf("%.9g\n", v); }
[Differentiable] float f(float x, float y) { return pow(x, y); }
export __extern_cpp int main()
{
    let a = fwd_diff(f)(diffPair(0.0, 1.0), diffPair(0.0, 0.0)); emit(a.p); emit(f(0.0, 0.0));
    let b = fwd_diff(f)(diffPair(0.0, 1.0), diffPair(1.0, 0.0)); emit(b.d);
    let c = fwd_diff(f)(diffPair(1e-7, 1.0), diffPair(0.5, 0.0)); emit(c.p); emit(c.d); emit(f(1e-7, 0.5));
    var px = diffPair(1e-7); var py = diffPair(0.5); bwd_diff(f)(px, py, 1.0); emit(px.d); emit(py.d);
    let d = fwd_diff(f)(diffPair(5e-7, 1.0), diffPair(2.0, 0.0)); emit(d.p); emit(d.d);
    let e = fwd_diff(f)(diffPair(-2.0, 1.0), diffPair(2.0, 0.0)); emit(e.p); emit(e.d); emit(f(-2.0, 2.0));
    return 0;
}

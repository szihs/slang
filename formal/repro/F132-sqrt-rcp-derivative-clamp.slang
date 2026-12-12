// The derivatives of rcp and sqrt clamp their argument (diff.meta.slang:2233, :2235):
// rcp:  -1 / max(1e-7, x*x)   -> wrong for |x| < 3.16e-4
// sqrt: 0.5 / sqrt(max(1e-7, x)) -> wrong for 0 < x < 1e-7
// slangc rcp-sqrt-clamp.slang -target exe -o r.exe -Xgenericcpp -I<repo>/include && ./r.exe
// Expected: d rcp(1e-4) = -1e8 (1/x gives -1.00000008e8), d rcp(-1e-3) = -1e6,
//           d sqrt(1e-8) = 5000, d sqrt(1e-10) = 50000, d length((1e-30, 0)) in direction (1,0) = 1,
//           d length((1e-4, 0)) in direction (1,0) = 1, d normalize((1e-4,0,0)).x in direction (1,0,0) = 0.
[noinline] void emit(float v) { printf("%.9g\n", v); }
[Differentiable] float frcp(float x) { return rcp(x); }
[Differentiable] float fdiv(float x) { return 1.0 / x; }
[Differentiable] float fsqrt(float x) { return sqrt(x); }
[Differentiable] float flen(float2 v) { return length(v); }
[Differentiable] float fnorm(float3 v) { return normalize(v).x; }
export __extern_cpp int main()
{
    emit(fwd_diff(frcp)(diffPair(1e-4, 1.0)).d); emit(fwd_diff(fdiv)(diffPair(1e-4, 1.0)).d);
    emit(fwd_diff(frcp)(diffPair(-1e-3, 1.0)).d); emit(fwd_diff(fdiv)(diffPair(-1e-3, 1.0)).d);
    emit(fwd_diff(fsqrt)(diffPair(1e-8, 1.0)).d); emit(fwd_diff(fsqrt)(diffPair(1e-10, 1.0)).d);
    emit(fwd_diff(flen)(diffPair(float2(1e-30, 0.0), float2(1.0, 0.0))).d);
    emit(fwd_diff(flen)(diffPair(float2(1e-4, 0.0), float2(1.0, 0.0))).d);
    emit(fwd_diff(fnorm)(diffPair(float3(1e-4, 0.0, 0.0), float3(1.0, 0.0, 0.0))).d);
    return 0;
}

// Finding 162: the defect loop (A), three forms of the same loop (B, C, D), the defect loop with r = r * x (M),
// and the defect loop for n = 1 to 6 (S, with a larger [MaxIters] so that n = 6 is in the bound).
// Run:      slangi <file>      (also: slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include && ./x.exe)
// Expected: A, B, C, D print 3.000000. M bwd prints 12.000000. S prints n for n = 1 to 5, then 5.000000 for n = 6.
// Observed (dc29aa6389): A prints 2.000000. M bwd prints 4.000000. S prints n - 1 for n = 1 to 5, then 5.000000.
[noinline] void emit(float v) { printf("%f\n", v); }
[Differentiable] float fA(float x, int n)
{ float r = 1.0; int k = 0; [MaxIters(4)] while (k < 5) { k = k + 1; r = r + x; if (k >= n) break; } return r; }
[Differentiable] float fB(float x, int n)
{ float r = 1.0; int k = 0; [MaxIters(4)] while (true) { k = k + 1; r = r + x; if (k >= n) break; } return r; }
[Differentiable] float fC(float x, int n)
{ float r = 1.0; [MaxIters(4)] for (int k = 0; k < 5; k++) { r = r + x; if (k + 1 >= n) break; } return r; }
[Differentiable] float fD(float x, int n)
{ float r = 1.0; int k = 0; [MaxIters(4)] while (k < 5) { if (k >= n) break; k = k + 1; r = r + x; } return r; }
[Differentiable] float fM(float x, int n)
{ float r = 1.0; int k = 0; [MaxIters(4)] while (k < 5) { k = k + 1; r = r * x; if (k >= n) break; } return r; }
[Differentiable] float fS(float x, int n)
{ float r = 1.0; int k = 0; [MaxIters(8)] while (k < 5) { k = k + 1; r = r + x; if (k >= n) break; } return r; }
export __extern_cpp int main()
{
    var a = diffPair(2.0); bwd_diff(fA)(a, 3, 1.0); printf("A while (k < 5), break at end: bwd "); emit(a.d);
    var b = diffPair(2.0); bwd_diff(fB)(b, 3, 1.0); printf("B while (true), break at end:  bwd "); emit(b.d);
    var c = diffPair(2.0); bwd_diff(fC)(c, 3, 1.0); printf("C for loop, break at end:      bwd "); emit(c.d);
    var d = diffPair(2.0); bwd_diff(fD)(d, 3, 1.0); printf("D while (k < 5), break at top: bwd "); emit(d.d);
    var m = diffPair(2.0); bwd_diff(fM)(m, 3, 1.0); printf("M while (k < 5), r = r * x:    bwd "); emit(m.d);
    printf("M while (k < 5), r = r * x:    fwd "); emit(fwd_diff(fM)(diffPair(2.0, 1.0), 3).d);
    for (int n = 1; n <= 6; n++) { var q = diffPair(2.0); bwd_diff(fS)(q, n, 1.0); printf("S n = %d: bwd ", n); emit(q.d); }
    return 0;
}

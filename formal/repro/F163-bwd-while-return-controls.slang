// Finding 163: the defect loop and three forms of the same function. Each one returns x1 + x1 for n = 4.
// Run:      slangi <file>      (also: slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include && ./x.exe)
// Expected: each line prints 0.000000 2.000000. Observed (dc29aa6389): line A prints 1.000000 1.000000.
[noinline] void emit2(float a, float b) { printf("%f %f\n", a, b); }
[Differentiable] float fA(float x0, float x1, int n)
{ float r = x0; [MaxIters(3)] while (r < 3.0) { r = r + x0; if (n > 0) return x1 + x1; } return r + x1; }
[Differentiable] float fB(float x0, float x1, int n)
{ float r = x0; [MaxIters(3)] for (int k = 0; k < 3; k++) { r = r + x0; if (n > 0) return x1 + x1; } return r + x1; }
[Differentiable] float fC(float x0, float x1, int n)
{ float r = x0; bool ret = false; [MaxIters(3)] while (true) { if (!(r < 3.0)) break; r = r + x0; if (n > 0) { ret = true; break; } } if (ret) return x1 + x1; return r + x1; }
[Differentiable] float fD(float x0, float x1, int n)
{ float r = x0; [MaxIters(3)] while (r < 3.0) { r = r + x0; return x1 + x1; } return r + x1; }
export __extern_cpp int main()
{
    var a0 = diffPair(2.0); var a1 = diffPair(-1.0); bwd_diff(fA)(a0, a1, 4, 1.0); printf("A while (r < 3), if (n > 0) return: "); emit2(a0.d, a1.d);
    var b0 = diffPair(2.0); var b1 = diffPair(-1.0); bwd_diff(fB)(b0, b1, 4, 1.0); printf("B for loop, if (n > 0) return:      "); emit2(b0.d, b1.d);
    var c0 = diffPair(2.0); var c1 = diffPair(-1.0); bwd_diff(fC)(c0, c1, 4, 1.0); printf("C while (true), if (..) break:      "); emit2(c0.d, c1.d);
    var d0 = diffPair(2.0); var d1 = diffPair(-1.0); bwd_diff(fD)(d0, d1, 4, 1.0); printf("D while (r < 3), return always:     "); emit2(d0.d, d1.d);
    return 0;
}

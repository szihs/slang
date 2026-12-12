// Finding 164: four forms of the defect loop that compile. Each function is x^2 for n = 3.
// Run:      slangi <file>        (also: slangc <file> -target hlsl -entry main -stage compute -o out.hlsl)
// Expected and observed: each line prints 4.000000 (d/dx of x^2 at x = 2).
[Differentiable] float fFor(float x, int n)
{ float r = 1.0; [MaxIters(2)] for (int k = 0; k < 2 && n > 0; k++) { r = r * x; } return r; }
[Differentiable] float fDo(float x, int n)
{ float r = 1.0; int k = 0; [MaxIters(2)] do { k = k + 1; r = r * x; } while (k < 2 && n > 0); return r; }
[Differentiable] float fAmp(float x, int n)
{ float r = 1.0; int k = 0; [MaxIters(2)] while (k < 2 & n > 0) { k = k + 1; r = r * x; } return r; }
[Differentiable] float fWhile(float x, int n)
{ float r = 1.0; int k = 0; [MaxIters(2)] while (k < 2 && n > 0) { k = k + 1; r = r * x; } return r; }
void main()
{
    var a = diffPair(2.0); bwd_diff(fFor)(a, 3, 1.0); printf("for, &&:   bwd %f\n", a.d);
    var b = diffPair(2.0); bwd_diff(fDo)(b, 3, 1.0);  printf("do, &&:    bwd %f\n", b.d);
    var c = diffPair(2.0); bwd_diff(fAmp)(c, 3, 1.0); printf("while, &:  bwd %f\n", c.d);
    printf("while, &&: fwd %f\n", fwd_diff(fWhile)(diffPair(2.0, 1.0), 3).d);
}

// Run: slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include && ./x.exe
// (slangi stops with "VM operand access out of bounds in working set section".)
// f(p, k) = p[k] + 2 p[0]. At k = 0: df/dp = (3, 0). Observed at dc29aa6389: "1 0" (the 2 p[0] gradient is overwritten).
[Differentiable] float f(float p[2], int k) { return p[k] + 2.0 * p[0]; }
export __extern_cpp int main()
{
    float a[2] = { 5.0, 7.0 }; float z[2] = { 0.0, 0.0 };
    var p = diffPair(a, z); bwd_diff(f)(p, 0, 1.0);
    printf("%f %f\n", p.d[0], p.d[1]);
    return 0;
}

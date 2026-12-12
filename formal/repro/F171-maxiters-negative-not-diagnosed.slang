// [MaxIters(-1)] gets no diagnostic.
// Run:      slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include      (also: slangi <file>)
// Observed: debug build: error E99997, assert failure slang-ir-autodiff-primal-hoist.cpp(1581):
//           index.maxIters >= 0. Release build, and debug build with SLANG_ASSERT=release-assert-only:
//           the C++ compiler rejects the output ("_S13" is not declared), and slangi stops with
//           "VM pointer access does not belong to a known section or parameter."   (dc29aa6389)
// Expected: an error at the attribute argument.
[noinline] void emit(float v) { printf("%f\n", v); }
[Differentiable] float f(float x, int n) { float r = x; int k = 0; [MaxIters(-1)] while (k < n) { r = r * x; k++; } return r; }
export __extern_cpp int main()
{
    var p = diffPair(2.0); bwd_diff(f)(p, 3, 1.0); emit(p.d);
    return 0;
}

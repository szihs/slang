// A [Differentiable] function that `throws` gives three errors about an interface that the program
// does not have, and then an internal error.
// Run:      slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include      (also: slangi <file>)
// Observed: three times "error[E38105]: interface requirement mismatch" (notes name `fwd_diff`,
//           `apply_bwd`, `remat`), then an assert failure: slang-check-decl.cpp(10368)
//           doesSignatureMatch on the debug build, and slang-check-decl.cpp(11580)
//           witnessTable->containsRequirement(requirementKey) on the release build.  (dc29aa6389)
// Expected: the derivative, or one diagnostic that says that a differentiable function cannot throw.
[noinline] void emit(float v) { printf("%f\n", v); }
enum E { Bad }
[Differentiable] float g(float x) throws E { if (x > 100.0) throw E.Bad; return x * x; }
[Differentiable] float f(float x, int n) { float r = 0.0; do { r = try g(x); } catch (e: E) { r = 1.0; } return r; }
export __extern_cpp int main()
{
    var p = diffPair(2.0); bwd_diff(f)(p, 3, 1.0); emit(p.d);
    return 0;
}

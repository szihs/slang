// F170 with no call: the declaration of a [Differentiable] function that `throws` is sufficient.
// Run:      slangi <file>        (also: slangc <file> -target exe -o x.exe)
// Observed: three times "error[E38105]: interface requirement mismatch" at `g`, then the assert
//           slang-check-decl.cpp(10368) doesSignatureMatch (debug build), or
//           slang-check-decl.cpp(11580) witnessTable->containsRequirement(requirementKey)
//           with SLANG_ASSERT=release-assert-only.                                (dc29aa6389)
enum E { Bad }
[Differentiable] float g(float x) throws E { if (x > 100.0) throw E.Bad; return x * x; }
export __extern_cpp int main() { return 0; }

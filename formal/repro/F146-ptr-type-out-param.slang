// R3: an IDifferentiablePtrType as an `out` (or `inout`) parameter of a [Differentiable] function.
// guide 07-autodiff.md:921: "Differentiable methods cannot have a type implementing
// IDifferentiablePtrType as an out or inout parameter, or a return type ... will result in a
// compile-time diagnostic error."
// Run: slangc F146-ptr-type-out-param.slang -target exe -o r3.exe -Xgenericcpp -I<repo>/include
// Observed: no diagnostic for the declaration; with the derivative call below, E99997
// "assert failure: slang-ir-autodiff.cpp(729): zeroMethod"; with SLANG_ASSERT=release-assert-only,
// exit 139 (segmentation fault). Without the bwd_diff/fwd_diff calls it compiles and runs.
struct P : IDifferentiablePtrType { typealias Differential = P; int idx; };
[Differentiable]
float f(float x, out P p) { p.idx = 1; return x * x; }
export __extern_cpp int main()
{
    var px = diffPair(3.0);
    bwd_diff(f)(px, 1.0);
    printf("%f\n", px.d);
    return 0;
}

// R2: bwd_diff(fwd_diff(f)) applied directly crashes the compiler.
// Run: slangc F145-bwd-of-fwd-crash.slang -target exe -o r2.exe -Xgenericcpp -I<repo>/include
//      (same with slangi, -target hlsl/spirv/metal/wgsl/glsl -entry ... )
// Observed (debug build): E99997 "assert failure: slang-ir.h(861): !inst || as<T>(inst)";
// with SLANG_ASSERT=release-assert-only: exit 139 (segmentation fault).
// Expected (guide 07-autodiff.md:885, "apply a single bwd_diff to a function that itself uses
// fwd_diff"; signature by Slang.DiffSig.bwd_fwd_val_in / bwd_fwd_dresult):
// q.d.p = d/dx(3x^2 dx) = 6x dx = 12, q.d.d = 3x^2 = 12.
// The same derivative through a wrapper function (df(x) = fwd_diff(f)(diffPair(x,1)).d) works.
[Differentiable]
float f(float x) { return x * x * x; }
export __extern_cpp int main()
{
    var q = diffPair(diffPair(2.0, 1.0));
    bwd_diff(fwd_diff(f))(q, diffPair(0.0, 1.0));
    printf("%f %f\n", q.d.p, q.d.d);
    return 0;
}

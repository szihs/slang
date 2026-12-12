// The user guide (07-autodiff.md:989) lists smoothstep among the built-in differentiable functions;
// the compiler rejects it with E41022. diff.meta.slang:2572-2597 gives it a primal substitute
// (__smoothstep_impl) that, unlike __sincos_impl, __dst_impl and __lit_impl, is not [Differentiable].
// slangc smoothstep-not-differentiable.slang -target exe -o s.exe -Xgenericcpp -I<repo>/include
// Expected (mathematics): t = 1/4, d/dx = 6 t (1 - t) / 4 = 0.28125.
[Differentiable] float f(float x) { return smoothstep(0.0, 4.0, x); }
export __extern_cpp int main()
{
    printf("%g\n", fwd_diff(f)(diffPair(1.0, 1.0)).d);
    return 0;
}

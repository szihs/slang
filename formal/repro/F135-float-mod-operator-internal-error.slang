// The float `%` operator inside a [Differentiable] function stops the compiler with an internal error.
// slangc float-mod-operator-ice.slang -target exe -o m.exe -Xgenericcpp -I<repo>/include
// (also -target hlsl / spirv; and with SLANG_ASSERT=release-assert-only)
[Differentiable] float g(float x) { return x % 2.0; }
export __extern_cpp int main()
{
    let r = fwd_diff(g)(diffPair(3.5, 1.0));
    printf("%f %f\n", r.p, r.d);
    return 0;
}

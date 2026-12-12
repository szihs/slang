// Control for F138: a call of the non-differentiable function floor is error E41022.
// slangc F138-control-floor-is-error.slang -target exe -o fc.exe -Xgenericcpp -I<repo>/include
// Expected: error[E41022]: derivative cannot be propagated through non-differentiable call
[Differentiable] float f(float x) { return floor(x); }
export __extern_cpp int main()
{
    printf("%g\n", fwd_diff(f)(diffPair(2.5, 1.0)).d);
    return 0;
}

// Control for F135: the function fmod in place of the operator % compiles and gives the derivative in x.
// slangc F135-control-fmod-function.slang -target exe -o mc.exe -Xgenericcpp -I<repo>/include && ./mc.exe
// Expected: "1.500000 1.000000"
[Differentiable] float g(float x) { return fmod(x, 2.0); }
export __extern_cpp int main()
{
    let r = fwd_diff(g)(diffPair(3.5, 1.0));
    printf("%f %f\n", r.p, r.d);
    return 0;
}

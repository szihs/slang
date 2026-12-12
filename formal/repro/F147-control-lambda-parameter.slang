// Control for F147: the lambda gets x as an argument, not as a capture. The compiler gives E41022.
// slangi F147-control-lambda-parameter.slang
[Differentiable]
float w(float x) { let f = (float y, float z) => y * z; return f(2.0, x); }
void main()
{
    let r = fwd_diff(w)(diffPair(3.0, 1.0));
    printf("%f %f\n", r.p, r.d);
}

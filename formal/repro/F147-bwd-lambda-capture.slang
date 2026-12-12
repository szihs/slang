// F147, backward mode: the derivative through the capture is also dropped. Prints "0.000000", must print "2.000000".
// slangi F147-bwd-lambda-capture.slang
[Differentiable]
float w(float x) { let f = (float y) => y * x; return f(2.0); }
void main()
{
    var p = diffPair(3.0);
    bwd_diff(w)(p, 1.0);
    printf("%f\n", p.d);
}

// F148: a literal and detach(x) as the result of a [Differentiable] no_diff float function. Each return gives E30019.
// slangi F148-nodiff-return-literal-detach.slang
[Differentiable]
no_diff float g(float x) { return 1.0; }
[Differentiable]
no_diff float h(float x) { return detach(x); }
void main() { printf("%f %f\n", g(2.0), h(2.0)); }

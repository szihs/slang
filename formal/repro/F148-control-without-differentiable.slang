// Control for F148: the same no_diff result type without [Differentiable] compiles.
// slangi F148-control-without-differentiable.slang
// Prints "3.000000 12.000000".
no_diff float myFunc(no_diff float a, float x, out float y) { y = a * x * x; return a; }
void main()
{
    float y;
    float r = myFunc(3.0, 2.0, y);
    printf("%f %f\n", r, y);
}

// Control for F146: the declaration alone gives no diagnostic. The guide says it is an error.
// slangi F146-ptr-type-out-param-no-call.slang
// Prints "9.000000 1".
struct P : IDifferentiablePtrType { typealias Differential = P; int idx; };
[Differentiable]
float f(float x, out P p) { p.idx = 1; return x * x; }
void main()
{
    P p;
    float r = f(3.0, p);
    printf("%f %d\n", r, p.idx);
}

// F146 with fwd_diff in place of bwd_diff. No diagnostic for the declaration; the compiler stops
// at a different assert in the debug build.
// slangi F146-ptr-type-out-param-fwd.slang
struct P : IDifferentiablePtrType { typealias Differential = P; int idx; };
[Differentiable]
float f(float x, out P p) { p.idx = 1; return x * x; }
void main()
{
    DifferentialPtrPair<P> pp;
    let r = fwd_diff(f)(diffPair(3.0, 1.0), pp);
    printf("%f %f\n", r.p, r.d);
}

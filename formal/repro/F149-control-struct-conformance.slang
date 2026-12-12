// Control for F149: the same type with the conformance on the struct declaration.
// slangi F149-control-struct-conformance.slang
// Prints "12.000000 12.000000", then "12.000000".
struct MyType : IDifferentiable { float x; float y; };
[Differentiable]
float g(MyType v) { return v.x * v.y; }
[Differentiable]
float h(float a) { MyType m = { a, 3.0 * a }; return g(m); }
void main()
{
    let r = fwd_diff(h)(diffPair(2.0, 1.0));
    printf("%f %f\n", r.p, r.d);
    var pa = diffPair(2.0);
    bwd_diff(h)(pa, 1.0);
    printf("%f\n", pa.d);
}

// R6: guide 07-autodiff.md:298-299: "`extension MyType : IDifferentiable { }` will make `MyType`
// differentiable retroactively." The synthesized MyType.Differential has no fields
// (trySynthesizeDifferentialAssociatedTypeRequirementWitness, slang-check-decl.cpp:4685-4693,
// looks at the members of the extension, which has none), so no field of MyType carries a
// derivative. Run: slangi F149-extension-conformance-empty-differential.slang
// Observed: error[E41031] "derivative is lost during assignment to non-differentiable location"
// pointing at the fields `x` and `y` of the struct declaration. With `struct MyType :
// IDifferentiable` instead, the program prints "12 12" and "12".
struct MyType { float x; float y; };
extension MyType : IDifferentiable { }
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

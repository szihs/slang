// R3b: an IDifferentiablePtrType result of a [Differentiable] function is accepted, and fwd_diff
// returns a DifferentialPtrPair. guide 07-autodiff.md:921 says this is a compile-time error.
// Run: slangc R3b-ptr-type-return-accepted.slang -target exe -o r3b.exe -Xgenericcpp -I<repo>/include && ./r3b.exe
// Observed: compiles, prints "10 20".
struct P : IDifferentiablePtrType { typealias Differential = P; int idx; };
[Differentiable]
P f(float x, P p) { return p; }
export __extern_cpp int main()
{
    P a = { 10 }; P b = { 20 };
    let r = fwd_diff(f)(diffPair(3.0, 1.0), DifferentialPtrPair<P>(a, b));
    printf("%d %d\n", r.p.idx, r.d.idx);
    return 0;
}

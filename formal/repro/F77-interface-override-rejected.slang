// The spec lets an inheriting interface override a default method with `override`; the compiler rejects it.
// Run:      slangc F77-interface-override-rejected.slang -target exe -o x
// Observed: error E30312: interface requirement cannot override a base declaration   (986e2f3d82)
// Spec:     types-interface.md:51-55: bodies "are added to the inheriting type (either a concrete `struct`
//           or another `interface`)" and "Inheriting types may override member functions by using the
//           `override` modifier".
[noinline] void emit(int v) { printf("%d\n", v); }
interface IA { int m() { return 1; } }
interface IB : IA { override int m() { return 2; } }
struct S : IB { }
int viaA<T : IA>(T t) { return t.m(); }
int viaB<T : IB>(T t) { return t.m(); }
int dynA(IA t) { return t.m(); }
export __extern_cpp int main() { S s; emit(s.m()); emit(viaA(s)); emit(viaB(s)); emit(dynA(s)); return 0; }

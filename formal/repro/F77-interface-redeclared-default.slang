// The same member redeclared in the derived interface without `override` is accepted with no warning and
// becomes a second requirement, so the answer depends on which interface the caller names.
// Run:      slangc F77-interface-redeclared-default.slang -target exe -o x && ./x
//           (DYLD_LIBRARY_PATH or LD_LIBRARY_PATH must name the build's lib directory)
// Observed: 2 / 1 / 2 / 1   (s.m(), generic over IA, generic over IB, value of type IA)
// Expected: 2 everywhere, or a diagnostic.
[noinline] void emit(int v) { printf("%d\n", v); }
interface IA { int m() { return 1; } }
interface IB : IA { int m() { return 2; } }
struct S : IB { }
int viaA<T : IA>(T t) { return t.m(); }
int viaB<T : IB>(T t) { return t.m(); }
int dynA(IA t) { return t.m(); }
export __extern_cpp int main() { S s; emit(s.m()); emit(viaA(s)); emit(viaB(s)); emit(dynA(s)); return 0; }

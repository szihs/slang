// Two generic extensions both give S a conformance to IFoo. No diagnostic; the one used follows
// the order of S's own base list.
// Run:      slangc F70-two-generic-extension-conformances.slang -target exe -o x && ./x
// Observed: 1      With `struct S : IB, IA`: 2.      (986e2f3d82)
interface IA {}
interface IB {}
interface IFoo { int foo(); }
struct S : IA, IB { }
extension<T : IA> T : IFoo { int foo() { return 1; } }
extension<T : IB> T : IFoo { int foo() { return 2; } }
int helper<T : IFoo>(T obj) { return obj.foo(); }
export __extern_cpp int main() { S s; printf("%d\n", helper(s)); return 0; }

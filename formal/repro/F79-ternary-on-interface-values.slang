// `?:` between two values of the same interface type is rejected, and the message prints internal names.
// Run:      slangc F79-ternary-on-interface-values.slang -target exe -o x
// Observed: error E39999: no overload for '?:' applicable to arguments of type
//           (bool, main....x.This, main....y.This)   (986e2f3d82)
// Expected: it compiles (both operands have type IP), or the message names IP.
[noinline] void emit(int v) { printf("%d\n", v); }
interface IP { int sum(); }
struct A : IP { int a; int sum() { return a; } }
struct B : IP { int b; int sum() { return b * 3; } }
export __extern_cpp int main() { for (int i = 0; i < 2; i++) { A a; a.a = 1; B b; b.b = 5; IP x = a; IP y = b; IP p = (i == 0) ? x : y; emit(p.sum()); } return 0; }

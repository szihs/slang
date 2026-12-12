// F79 boundary: a user generic function with two parameters of type T fails in the same way as `?:`.
// Run:      slangc F79-generic-pick-on-interface-values.slang -target exe -o x
// Observed: error E30442 cannot deduce generic argument   (dc29aa6389, Mac debug)
//           With the explicit argument `pick<IP>(false, x, y)` the program compiles and prints 15.
[noinline] void emit(int v) { printf("%d\n", v); }
interface IP { int sum(); }
struct A : IP { int a; int sum() { return a; } }
struct B : IP { int b; int sum() { return b * 3; } }
T pick<T>(bool c, T a, T b) { if (c) return a; return b; }
export __extern_cpp int main() { A a; a.a = 1; B b; b.b = 5; IP x = a; IP y = b; IP p = pick(false, x, y); emit(p.sum()); return 0; }

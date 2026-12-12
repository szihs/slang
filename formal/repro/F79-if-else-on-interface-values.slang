// F79 control: the same choice as F79-ternary-on-interface-values.slang, written with if and else.
// Run:      slangc F79-if-else-on-interface-values.slang -target exe -o x && ./x
// Observed: 1 / 15   (dc29aa6389, Mac debug)
[noinline] void emit(int v) { printf("%d\n", v); }
interface IP { int sum(); }
struct A : IP { int a; int sum() { return a; } }
struct B : IP { int b; int sum() { return b * 3; } }
export __extern_cpp int main() { for (int i = 0; i < 2; i++) { A a; a.a = 1; B b; b.b = 5; IP x = a; IP y = b; IP p; if (i == 0) p = x; else p = y; emit(p.sum()); } return 0; }

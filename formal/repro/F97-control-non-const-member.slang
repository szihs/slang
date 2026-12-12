// Control for F97: the same structs without `const`. The default value 3 is applied.
// Run:      slangi F97-control-non-const-member.slang
// Observed: 4 3 3 7 3 4 3.
[noinline] void emit(int v) { printf("%d\n", v); }
struct T { int a = 1; int c = 3; __init() { a = 4; } }
struct U { int a = 1; int c = 3; }
struct V { int c = 3; int a; __init(int x) { a = x + c; } }
void main() { T t; emit(t.a); emit(t.c); U u = {}; emit(u.c); U w = {7}; emit(w.a); emit(w.c); V v = V(1); emit(v.a); emit(v.c); }

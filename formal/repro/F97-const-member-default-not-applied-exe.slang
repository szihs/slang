// F97, the same program as F97-const-member-default-not-applied.slang, with a host entry point for -target exe.
// Run:      slangc F97-const-member-default-not-applied-exe.slang -target exe -o f97 (add -Xgenericcpp -I<slang include folder>), then run f97
// Expected: 4 3 3 7 3 4 3.
[noinline] void emit(int v) { printf("%d\n", v); }
struct T { int a = 1; const int c = 3; __init() { a = 4; } }
struct U { int a = 1; const int c = 3; }
struct V { const int c = 3; int a; __init(int x) { a = x + c; } }
export __extern_cpp int main() { T t; emit(t.a); emit(t.c); U u = {}; emit(u.c); U w = {7}; emit(w.a); emit(w.c); V v = V(1); emit(v.a); emit(v.c); return 0; }

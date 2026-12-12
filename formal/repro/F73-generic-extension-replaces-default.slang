// A member of a generic extension replaces a defaulted interface requirement for every
// conforming type that does not override it, in direct calls and in the witness table.
// Run:      slangc F73-generic-extension-replaces-default.slang -target exe -o x && ./x
// Observed: 9 9 7 7      (986e2f3d82)
// No document describes this.
interface I { int m(); int k() { return 1; } }
struct S : I { int m() { return 5; } }
struct R : I { int m() { return 6; } override int k() { return 7; } }
extension<T : I> T { int k() { return 9; } }
int f<T : I>(T t) { return t.k(); }
export __extern_cpp int main() { S s; R r; printf("%d %d %d %d\n", f(s), s.k(), f(r), r.k()); return 0; }

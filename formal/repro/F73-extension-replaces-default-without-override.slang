// An extension member replaces an interface's default implementation with no `override`.
// Run:      slangc F73-extension-replaces-default-without-override.slang -target exe -o x && ./x
// Observed: 2 2      (986e2f3d82, ea72807df1)
// The same member written in the struct itself is error E30853 (missing 'override'), and the
// user guide says the keyword is required (06-interfaces-generics.md:63).
interface I { int m() { return 1; } }
struct S : I { }
extension S { int m() { return 2; } }
int viaG<T : I>(T t) { return t.m(); }
export __extern_cpp int main() { S s; printf("%d %d\n", s.m(), viaG(s)); return 0; }

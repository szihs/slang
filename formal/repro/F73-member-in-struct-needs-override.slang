// F73 control: the member of F73-extension-replaces-default-without-override.slang, written in the struct.
// Run:      slangc F73-member-in-struct-needs-override.slang -target exe -o x
// Observed: error E30853 (missing 'override')   (dc29aa6389, Mac debug)
interface I { int m() { return 1; } }
struct S : I { int m() { return 2; } }
int viaG<T : I>(T t) { return t.m(); }
export __extern_cpp int main() { S s; printf("%d %d\n", s.m(), viaG(s)); return 0; }

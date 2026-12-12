// F70: the direct call on the type of F70-duplicate-conformance-order.slang is an ambiguity error.
// Run:      slangc F70-direct-call-ambiguous.slang -target exe -o x
// Observed: error E39999 ambiguous call to 'm'   (dc29aa6389, Mac debug)
interface I { int m(); }
struct S { }
extension S : I { int m() { return 1; } }
extension S : I { int m() { return 2; } }
export __extern_cpp int main() { S s; printf("%d\n", s.m()); return 0; }

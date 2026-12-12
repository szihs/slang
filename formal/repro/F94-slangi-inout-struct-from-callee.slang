// F94 with a struct: an inout struct passed from a helper function fails on slangi.
// Run:      slangi F94-slangi-inout-struct-from-callee.slang
// Observed: "VM pointer access does not belong to a known section or parameter." and exit status 5.
// Expected: 50.
struct S { uint a; uint b; }
void f(inout S c) { c.b = 50u; }
void case0() { S s; s.a = 1u; s.b = 2u; f(s); printf("%u\n", s.b); }
void main() { case0(); }

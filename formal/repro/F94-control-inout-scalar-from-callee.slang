// Control for F94: an inout scalar passed from a helper function works on slangi.
// Run:      slangi F94-control-inout-scalar-from-callee.slang
// Observed: prints 50.
void f(inout uint c) { c = 50u; }
void case0() { uint s = 3u; f(s); printf("%u\n", s); }
void main() { case0(); }

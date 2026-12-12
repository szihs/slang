// slangi: an inout array or struct argument passed from a function other than the entry point fails at run time.
// Run:      slangi F94-slangi-inout-aggregate-from-callee.slang
// Observed: "VM pointer access does not belong to a known section or parameter." and exit code 5
//           (same with SLANG_ASSERT=release-assert-only, and on the Linux release build at ea72807df1).
// Expected: 50. The same call written directly in main() prints 50, an inout scalar passed from a
//           helper prints 50, and -target exe prints 50. An inout struct fails the same way.
// Mac debug build at 986e2f3d82.
void f(inout uint c[4]) { c[2] = 50u; }
void case0() { uint s[4]; s[0]=1u; s[1]=2u; s[2]=3u; s[3]=4u; f(s); printf("%u\n", s[2]); }
void main() { case0(); }

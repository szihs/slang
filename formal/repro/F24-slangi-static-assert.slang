// slangi: a static_assert that holds stops the bytecode generator. The core module's
// `determinant` has one (F24-slangi-determinant-unimplemented.slang).
// Run:      slangi F24-slangi-static-assert.slang
// Observed: error E99997 "unimplemented: VM bytecode gen for inst." exit 5 (dc29aa6389).
// Expected: prints 2.
[noinline] int f(int x) { static_assert(true, "always"); return x + 1; }
void main() { printf("%d\n", f(1)); }

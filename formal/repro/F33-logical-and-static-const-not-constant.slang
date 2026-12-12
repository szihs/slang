// `static const bool s = 2 && 4;` is rejected, while the same expression in a function compiles.
// Run:      slangc F33-logical-and-static-const-not-constant.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed: error E31226 "initializer of static const global 's' does not evaluate to a
//           compile-time constant", for both s and s1. The local `bool q = 2 && 4;` only warns.
// Compiler at 986e2f3d82 (Mac debug) and ea72807df1 (Linux release): same result. Not a regression test yet.

static const bool s = 2 && 4;
static const int s1 = 2 && 4;
RWStructuredBuffer<int> o;
[numthreads(1,1,1)] void main(){ bool q = 2 && 4; o[0] = s ? 1 : 0; o[1] = s1; o[2] = q ? 1 : 0; }

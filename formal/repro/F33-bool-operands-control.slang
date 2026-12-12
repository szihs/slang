// Control for F33: `&&` with bool operands in a `static const` initializer compiles.
// Run:      slangc F33-bool-operands-control.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed on the Mac debug build at dc29aa6389: exit 0, no diagnostics.
static const bool sb = true && false;
static const bool sc = (2 != 0) && (4 != 0);
RWStructuredBuffer<int> o;
[numthreads(1,1,1)] void main(){ o[0] = sb ? 1 : 0; o[1] = sc ? 1 : 0; }

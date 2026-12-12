// The same two declarations as F52-extern-export-overload-order.slang, in the other order.
// Run:      slangc F52-export-extern-overload-order-swapped.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed on the Mac debug build at dc29aa6389: E39999 ambiguous call to 'f'.
// The first order gives E30019 "got 'R1_'": the call picks the extern declaration.

struct Z_ {}; struct R1_ {}; struct R2_ {};
export R2_ f(int16_t x) { return {}; }
extern R1_ f(int8_t x);
void t() { Z_ z = f(1); }
void main() {}

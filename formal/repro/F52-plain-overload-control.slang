// Control for F52: the same two overloads without `extern` and `export`.
// Run:      slangc F52-plain-overload-control.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed on the Mac debug build at dc29aa6389: E39999 ambiguous call to 'f'. Swapping the two
// declarations gives the same error.

struct Z_ {}; struct R1_ {}; struct R2_ {};
R1_ f(int8_t x) { return {}; }
R2_ f(int16_t x) { return {}; }
void t() { Z_ z = f(1); }
void main() {}

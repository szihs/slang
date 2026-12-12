// Observation, not a finding: the spec's overload-resolution chapter is a TODO, and the
// implementation makes every pair of widening overloads ambiguous.
// Run:      slangc obs-overload-ties.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed: E39999 "ambiguous call" for f(int8_t), g(int), h(half) and k(1).
//           p(x, y) with two ints picks p(int64_t, int64_t) over p(int, double): the ranking
//           is by summed cost, not by per-argument comparison.
// Compiler at 986e2f3d82 (Mac debug) and ea72807df1 (Linux release): same result. Not a regression test yet.

struct R1 {}; struct R2 {}; struct Z_ {};
R1 f(int16_t x) { return {}; }
R2 f(int x) { return {}; }
R1 g(float x) { return {}; }
R2 g(double x) { return {}; }
R1 h(float x) { return {}; }
R2 h(double x) { return {}; }
R1 k(int8_t x) { return {}; }
R2 k(int16_t x) { return {}; }
R1 p(int64_t a, int64_t b) { return {}; }
R2 p(int a, double b) { return {}; }
void t(int8_t a, int i, half hf, int x, int y)
{
    f(a); g(i); h(hf); k(1);
    Z_ z = p(x, y);
}
void main() {}

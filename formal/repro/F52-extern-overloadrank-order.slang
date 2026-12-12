// extern + [OverloadRank]: the comparator is not transitive, and the result depends on declaration order.
// Run:      slangc F52-extern-overloadrank-order.slang -target spirv-asm -stage compute -entry main
// Observed over the six orders of the three f declarations (0 = definition, 1 = ranked extern, 2 = int16_t):
//   (0,1,2) (0,2,1) (2,0,1): E39999 ambiguous.   (1,0,2) (1,2,0) (2,1,0): picks R1_.
//           Proved on the model: extern_rank_intransitive, extern_rank_order_dependent.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1. Same result on both.
// Not a regression test yet.

struct Z_ {}; struct R1_ {}; struct R2_ {};
R1_ f(int8_t x) { return {}; }
[OverloadRank(1)] extern R1_ f(int8_t x);
R2_ f(int16_t x) { return {}; }
void t() { Z_ z = f(1); }
void main() {}

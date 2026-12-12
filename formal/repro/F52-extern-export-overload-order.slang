// A call between an extern and an export overload depends on declaration order.
// Run:      slangc F52-extern-export-overload-order.slang -target spirv-asm -stage compute -entry main
// Observed: as written (extern first) the call picks the extern, `got R1_`. With the two f declarations
//           swapped the call is E39999 ambiguous.
// Cause:    getExportRank (slang-check-overload.cpp:2208-2215) is not antisymmetric:
//           (extern, export) gives -1 and (export, extern) gives 0.
//           Proved on the model: Slang.Conv.Compare.export_not_antisymmetric, export_order_dependent.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1. Same result on both.
// Not a regression test yet.

struct Z_ {}; struct R1_ {}; struct R2_ {};
extern R1_ f(int8_t x);
export R2_ f(int16_t x) { return {}; }
void t() { Z_ z = f(1); }
void main() {}

// 13 scalar conversions the compiler performs silently are in neither list of the spec.
// Run:      slangc F36-conversions-missing-from-spec.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed: exit 0, no diagnostics.
// Spec:     expressions-conversions.md:252-266 lists "wider integer type, same signedness" and
//           "half to float"; :268-284 lists same-width sign changes. Missing: uint8_t -> int16_t,
//           int, int64_t; uint16_t -> int, int64_t; uint -> int64_t; int8_t -> uint16_t, uint,
//           uint64_t; int16_t -> uint, uint64_t; int -> uint64_t; half -> double.
//           (Lean: Slang.Conv.Theorems.spec_not_implicit_exactly.)
// Compiler at 986e2f3d82 (Mac debug) and ea72807df1 (Linux release): same result. Not a regression test yet.

void t(int8_t a, half h, uint8_t c)
{
    uint b = a;      // a negative value changes silently
    double d = h;
    int16_t e = c;
}
void main() {}

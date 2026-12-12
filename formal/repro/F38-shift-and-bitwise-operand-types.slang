// Shift and bitwise operators: the spec's signatures and the compiler disagree.
// Run:      slangc F38-shift-and-bitwise-operand-types.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed: b << 1 has type 'int'. i << 1.0f, i & 1.0f, ~f and f << 1 are error E39999
//           "bitwise/shift operator ... requires integer operands".
// Spec:     expressions-operators.md:91 gives `T operator << (T lhs, int amount)` for ILogical
//           types, which include bool, so b << 1 would be bool; the amount is an int reached by
//           implicit conversion, and nothing says the operands must be integers.
// Source:   the shift generic requires __BuiltinIntegerType (core.meta.slang:3352-3356);
//           the float rejection is at slang-check-expr.cpp:5113-5124.
// Compiler at 986e2f3d82 (Mac debug) and ea72807df1 (Linux release): same result. Not a regression test yet.

struct Z_ {};
void t(bool b, int i, float f)
{
    Z_ a = b << 1;
    Z_ c = i << 1.0f;
    Z_ d = i & 1.0f;
    Z_ e = ~f;
    Z_ g = f << 1;
}
void main() {}

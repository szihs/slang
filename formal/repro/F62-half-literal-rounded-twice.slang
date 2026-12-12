// A decimal `half` literal is rounded to double and then to half. The literal below is
// 1 + 2^-11 + 2^-60: one rounding to nearest gives 0x3C01 (15361); the compiler gives 0x3C00.
// Rule 3 of the spec's float literal rules (expressions-literal.md:257) asks for one rounding.
// Run:      slangi F62-half-literal-rounded-twice.slang
// Observed: 15360        (986e2f3d82, ea72807df1)
// Expected: 15361
// Source: slang-lexer.cpp:1339-1350. Public issue shader-slang/slang#12042 (open) lists this as
// an unchecked item, confirmed there by reading.
void main()
{
    half h = 1.000488281250000000867361737988403547205962240695953369140625h;
    printf("%u\n", uint(bit_cast<uint16_t>(h)));
}

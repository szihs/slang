// A C-style cast of a character literal, or of `~0`, to a builtin scalar type gives 0.
// Run:      slangi F56-c-style-cast-of-literal-is-zero.slang
// Observed: 0 / 0 / 0 / 0.000000 / 0     then 65 / -1 for the T(x) form   (986e2f3d82, ea72807df1)
// Expected: 65 / -1 / 4294967295 / 65.000000 / 66
// The HLSL output has `int(0)`. The same happens under `#language slang 2026`.
// Cause: the legacy `(Struct)0` rule (source/slang/semantic-checking/slang-check-expr.cpp:8417-8433)
// applies to any struct declaration, which includes the builtin scalar types, and it decides
// whether the argument is zero by reading the literal's token again with getIntegerLiteralValue.
// A character literal's token reads as 0, and for `~0` the token is `0`. The checked value is in
// intLitArg->value.
void main()
{
    printf("%d\n", (int)'A');
    printf("%d\n", (int)~0);
    printf("%u\n", (uint)~0u);
    printf("%f\n", (float)'A');
    int k = (int)'B';
    printf("%d\n", k);
    printf("%d\n", int('A'));
    printf("%d\n", int(~0));
}

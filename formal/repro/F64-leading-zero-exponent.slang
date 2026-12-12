// A decimal float literal with a leading zero and an exponent is read as an octal integer
// with the suffix `e5`. The spec's float grammar (expressions-literal.md, DecFloatLiteralBodyForm1)
// accepts `0123e5` as 12300000.0, and so does C.
// Run:      slangi F64-leading-zero-exponent.slang
// Observed: warning 10002, error E39999 "invalid suffix on integer literal"   (dc29aa6389)
// Expected: 12300000.000000
void main()
{
    float b = 0123e5;
    printf("%f\n", b);
}

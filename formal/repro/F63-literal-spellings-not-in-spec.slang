// Literal spellings that the compiler accepts and the spec grammar (expressions-literal.md) does not have.
// Run:      slangi F63-literal-spellings-not-in-spec.slang
// Observed: 0 0 0 / 1.500000 1.000000 0.500000 0.000000 / inf      (dc29aa6389)
// Expected: an error for each literal: the grammar has no radix prefix without digits,
//           and a hex float must have an exponent (`p`).
void main()
{
    printf("%d %d %u\n", 0x, 0b, 0xu);
    printf("%f %f %f %f\n", 0x1.8, 0x1., 0x.8, 0x.);
    printf("%f\n", 0x#INF);
}

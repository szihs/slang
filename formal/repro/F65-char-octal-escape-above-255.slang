// Octal escapes above 255 in a character literal are accepted with no diagnostic.
// The spec limits octal escapes to 0-255 (expressions-literal.md:452).
// Run:      slangi F65-char-octal-escape-above-255.slang
// Observed: 511 256 65        (986e2f3d82, ea72807df1)
// Source: slang-lexer.cpp:1515-1533.
void main()
{
    printf("%d %d %d\n", int('\777'), int('\400'), int('\101'));
}

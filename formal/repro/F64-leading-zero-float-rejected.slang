// A decimal float literal that starts with 0 is lexed as an octal integer first.
// The spec's float grammar (expressions-literal.md:188-192) accepts all of these, and so does C.
// Run:      slangi F64-leading-zero-float-rejected.slang
// Observed at 986e2f3d82 and ea72807df1:
//   09.5     warning 10002 ('0' prefix indicates octal literal), error 10003 (invalid digit '9')
//   0123e5   error E39999 invalid suffix on integer literal (in a struct-typed context)
//   01.5     accepted as 1.5, with warning 10002
// Also rejected: 08.  00.8  01.8  01e1
// Source: slang-lexer.cpp:2111-2125 lexes the whole number in base 8.
void main()
{
    float a = 09.5;
    float b = 0123e5;
    float c = 01.5;
    printf("%f %f %f\n", a, b, c);
}

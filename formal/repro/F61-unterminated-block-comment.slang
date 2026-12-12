// A block comment that is never closed is accepted without a diagnostic.
// The spec says it is an error (lexical-structure.md:48, spec at 969c10a).
// Run:      slangc F61-unterminated-block-comment.slang -target spirv-asm -stage compute -entry main -o /dev/null
// Observed: exit code 0, no output      (986e2f3d82, ea72807df1)
// Source: slang-lexer.cpp:432-434 has a TODO for the diagnostic.
void main(){}
/* never closed
// The two spec files on integer literals (lexical-structure.md, expressions-literal.md) disagree.
// This program shows which rule the compiler follows.
// Run:      slangi F66-integer-literal-spec-conflicts.slang
// Observed: 8 / int / int64_t / 1000 1 1     (dc29aa6389). slangc gives warning 10002 for 010.
// lexical-structure.md:   010 is 10, `1l` is int64_t, `_` between digits is ignored.
// expressions-literal.md: 010 is 8 (deprecated octal), `1l` is int, the grammar has no `_`.
void t(int x) { printf("int\n"); }
void t(int64_t x) { printf("int64_t\n"); }
void main()
{
    printf("%d\n", 010);
    t(1l);
    t(1ll);
    printf("%d %d %d\n", 1_000, 1_, 0x_1);
}

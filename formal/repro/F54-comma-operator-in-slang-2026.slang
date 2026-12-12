#language slang 2026
// The spec says that from Slang 2026 the comma is no longer an expression operator
// (expressions-operator-precedence.md:25-28, declarations-operators.md:48-53, spec at 969c10a).
// The user guide says it is removed only inside parentheses (docs/user-guide/11-language-version.md:54),
// and that is what the compiler does (slang-parser.cpp:9766-9778): everywhere else it is still the
// C comma operator, with no warning.
// Run:      slangi F54-comma-operator-in-slang-2026.slang
// Observed: stmt 5 6 / return 2 / while 4 3 / if taken k=3 / for 3 7   (exit 0)
// With `int x = (a, b);` added the file is rejected with E30019, because (a, b) is a tuple.
int pick(int a, int b) { return a, b; }
void main()
{
    int x = 0, y = 0;
    x = 5, y = 6;
    printf("stmt %d %d\n", x, y);
    printf("return %d\n", pick(1, 2));
    int i = 0, n = 0;
    while (i++, i < 4) { n++; }
    printf("while %d %d\n", i, n);
    int k = 0;
    if (k = 3, k == 3) printf("if taken k=%d\n", k);
    int j = 0;
    for (i = 0, j = 10; i < 3; i++, j--) {}
    printf("for %d %d\n", i, j);
}

// F54: the comma operator outside parentheses under `#language slang 2026`.
// Run:      slangi F54-comma-in-slang-2026.slang
// Observed on the Mac debug build at dc29aa6389: stmt 5 6 / return 2 / while 4 3 / if taken k=3 / for 3 7, exit 0.
// The same program as F54-comma-operator-in-slang-2026.slang, with the comments before the #language line.
#language slang 2026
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

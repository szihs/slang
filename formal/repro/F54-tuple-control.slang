// Control for F54: inside parentheses, the comma makes a tuple in Slang 2026.
// Run:      slangi F54-tuple-control.slang
// Observed on the Mac debug build at dc29aa6389: error E30019, expected 'int', got 'Tuple<int, int>'.
#language slang 2026
void main()
{
    int a = 1;
    int b = 2;
    int x = (a, b);
    printf("%d\n", x);
}

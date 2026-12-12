// slangi m.slang
// Expected: "1 1" (the member S.f is the inner declaration in both places).
// Observed: "2 1": the field initializer calls the global f, the method calls S.f.
int f() { return 2; }
struct S
{
    static int f() { return 1; }
    int x = f();
    int m() { return f(); }
}
void main()
{
    S s = {};
    printf("%d %d\n", s.x, s.m());
}

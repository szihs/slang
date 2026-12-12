// Expected: "1 1", "3", "5" (the member/namespace f is the innermost declaration).
// Observed: "2 1", "2", "5": initializers call the global f.
int f() { return 2; }
struct S
{
    static int f() { return 1; }
    int x = f();
    int y = S.f();
}
namespace N
{
    int f() { return 3; }
    static int kn = f();
}
struct T
{
    static int g() { return 5; }
    int z = g();
}
export __extern_cpp int main()
{
    S t = {};
    printf("%d %d\n", t.x, t.y);
    printf("%d\n", N.kn);
    T u = {};
    printf("%d\n", u.z);
    return 0;
}

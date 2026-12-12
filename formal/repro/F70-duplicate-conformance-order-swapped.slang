// F70 control: the file F70-duplicate-conformance-order.slang with the two extension blocks swapped.
// Run:      slangc F70-duplicate-conformance-order-swapped.slang -target exe -o x && ./x
// Observed: 2 / 2   (dc29aa6389, Mac debug). The original order prints 1 / 1.
interface I { int m(); }
struct S { }
extension S : I { int m() { return 2; } }
extension S : I { int m() { return 1; } }
int viaG<T : I>(T t) { return t.m(); }
int viaE(I t) { return t.m(); }
export __extern_cpp int main()
{
    S s;
    printf("%d\n", viaG(s));
    printf("%d\n", viaE(s));
    return 0;
}

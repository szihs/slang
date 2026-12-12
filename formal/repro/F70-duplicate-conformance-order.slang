// Two extensions both make S conform to I, with different implementations. No diagnostic.
// Run:      slangc F70-duplicate-conformance-order.slang -target exe -o x && ./x
// Observed: 1 / 1      With the two extension blocks swapped: 2 / 2.   (986e2f3d82, ea72807df1)
// A direct call s.m() is error E39999 (ambiguous call).
// Lean: Slang.Generics.incoherent_order_dependent.
interface I { int m(); }
struct S { }
extension S : I { int m() { return 1; } }
extension S : I { int m() { return 2; } }
int viaG<T : I>(T t) { return t.m(); }
int viaE(I t) { return t.m(); }
export __extern_cpp int main()
{
    S s;
    printf("%d\n", viaG(s));
    printf("%d\n", viaE(s));
    return 0;
}

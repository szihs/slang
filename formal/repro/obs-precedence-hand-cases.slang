// hand cases: ternary, assignment, unary, is/as, generic '>'
interface IA { int get(); }
struct A : IA { int get() { return 1; } }
struct G<let N : int> { int n() { return N; } }
int rd(int x) { return x; }
export __extern_cpp int main()
{
    int a = rd(1), b = rd(2), c = rd(3), d = rd(4), e = rd(5);
    // ternary is right-associative (level 13)
    printf("t1 %d (want %d)\n", a ? b : c ? d : e, a ? b : (c ? d : e));
    int z = rd(0);
    printf("t2 %d (want %d; left grouping would give %d)\n", z ? b : z ? d : e, z ? b : (z ? d : e), (z ? b : z) ? d : e);
    printf("t3 %d (want %d; left grouping would give %d)\n", a ? z : b ? d : e, a ? z : (b ? d : e), (a ? z : b) ? d : e);
    // ternary binds tighter than assignment, looser than ||
    int x = 0; x = z ? b : c; printf("t4 %d (want 3)\n", x);
    printf("t5 %d (want %d)\n", z || a ? b : c, (z || a) ? b : c);
    // unary binds tighter than multiplicative; postfix tighter than prefix
    printf("u1 %d (want %d)\n", -a * b, (-a) * b);
    printf("u2 %d (want %d)\n", int(!z == a), int((!z) == a));
    printf("u3 %d (want %d)\n", ~a << b, (~a) << b);
    int arr[3] = { 10, 20, 30 };
    printf("u4 %d (want %d)\n", -arr[1], -(arr[1]));
    int y = 5; printf("u5 %d", -y++); printf(" y=%d (want -5 y=6)\n", y);
    // assignment is right-associative; compound assignment shares the level
    int p = 0, q = 0; p = q = c + d; printf("as1 %d %d (want 7 7)\n", p, q);
    p = 1; q = 2; p += q *= c; printf("as2 %d %d (want 7 6)\n", p, q);
    // generic argument closing
    G<2> g2; printf("g1 %d (want 2)\n", g2.n());
    G<(3 > 2 ? 7 : 8)> g3; printf("g2 %d (want 7)\n", g3.n());
    G<(16 >> 2)> g4; printf("g3 %d (want 4)\n", g4.n());
    return 0;
}

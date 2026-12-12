// The private-member example of guide 04:130-152 with a body that writes the member, as the guide shows.
// Expected: only the E30600 at outerFunc. Observed: also E30011 because f is not [mutating].
module m;
struct MyType
{
    private int member;
    int f() { member = 5; return member; }
    struct ChildType
    {
        int g(MyType t) { return t.member; }
    }
}
void outerFunc(MyType t) { t.member = 2; }
[numthreads(1,1,1)] void main() {}

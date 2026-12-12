// slangc privmutating.slang -target hlsl -entry main -stage compute -o privmutating.hlsl
// Control: with [mutating] on f, only the E30600 at outerFunc remains, as the guide shows.
module privmutating;
struct MyType
{
    private int member;
    [mutating] int f() { member = 5; return member; }
    struct ChildType
    {
        int g(MyType t) { return t.member; }
    }
}
void outerFunc(MyType t) { t.member = 2; }
[numthreads(1,1,1)] void main() {}

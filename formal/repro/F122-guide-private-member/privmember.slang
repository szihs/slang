// slangc privmember.slang -target hlsl -entry main -stage compute -o privmember.hlsl
// The same program as F122-guide-private-example/m.slang, with a file name that is unique.
module privmember;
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

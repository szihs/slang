// Command (from this folder): timeout 60 slangi rethrow-struct-as-int.slang ; slangc rethrow-struct-as-int.slang -target hlsl -entry main -stage compute -o r.hlsl && dxc -T cs_6_2 -E main r.hlsl
// Expected: error: SE thrown out of g which throws int. Observed: accepted; slangi prints 11 9.
[noinline] void emit(int v) { printf("%d\n", v); }
struct SE { int a; int b; }
int fa(int x) throws SE { if (x > 0) { SE s; s.a = 11; s.b = 12; throw s; } return x; }
int g(int x) throws int
{
    do { return try fa(x); }
    catch (e : SE) { throw e; }
}
void main()
{
    do { emit(try g(1)); } catch (e : int) { emit(e); }
    emit(9);
}

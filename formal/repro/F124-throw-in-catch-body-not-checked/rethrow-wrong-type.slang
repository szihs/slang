// Command (from this folder): timeout 60 slangi rethrow-wrong-type.slang
// Expected: error: EA thrown out of g which throws EB (statements-throw.md:28-31). Observed: accepted; prints 5 9.
[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
enum EB { B1 }
int fa(int x) throws EA { if (x > 0) throw EA.A1; return x; }
int g(int x) throws EB
{
    do { return try fa(x); }
    catch (e : EA) { throw e; }
}
void main()
{
    do { emit(try g(1)); } catch (e : EB) { emit(5); }
    emit(9);
}

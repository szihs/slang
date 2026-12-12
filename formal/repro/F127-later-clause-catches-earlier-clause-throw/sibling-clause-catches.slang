// Command (from this folder): timeout 60 slangi sibling-clause-catches.slang
// Expected: 1 3 (the throw in the first clause body leaves the do-catch, statements-throw.md:18-24 and statements-do-catch.md:21-24). Observed: 1 2 20.
[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
enum EB { B1 }
int fa(int x) throws EA { if (x > 0) throw EA.A1; return x; }
int g(int x) throws EB
{
    do { return try fa(x); }
    catch (e : EA) { emit(1); throw EB.B1; }
    catch (e : EB) { emit(2); return 20; }
}
void main()
{
    do { emit(try g(1)); } catch (e : EB) { emit(3); }
}

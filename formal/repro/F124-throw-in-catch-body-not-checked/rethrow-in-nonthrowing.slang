// Command (from this folder): timeout 60 slangi rethrow-in-nonthrowing.slang ; also with SLANG_ASSERT=release-assert-only
// Expected: error: the throw in the catch body escapes main, which has no throws clause (statements-throw.md:11-13). Observed: E99997 assert slang-ir-lower-error-handling.cpp(170) throwAttr; release-assert-only: segfault (139).
[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
int fa(int x) throws EA { if (x > 0) throw EA.A1; return x; }
void main()
{
    do { emit(try fa(1)); }
    catch (e : EA) { emit(7); throw e; }
    emit(9);
}

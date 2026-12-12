// Command (from this folder): timeout 60 slangi throw-to-catch-all.slang ; also with SLANG_ASSERT=release-assert-only
// Expected: 2 3. Observed: E99997 assert slang-ir-sccp.cpp(1524) param; release-assert-only: segfault (139).
[noinline] void emit(int v) { printf("%d\n", v); }
void main()
{
    do { throw 1; } catch { emit(2); }
    emit(3);
}

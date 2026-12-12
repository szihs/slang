// Command (from this folder): timeout 60 slangi if-let-conditional.slang
// Expected: 7 9 (03-convenience-features.md:572-573). Observed: E30027 'hasValue' is not a member of 'Conditional<int, 1>'.
// ug_if_let_conditional
// documents: docs/user-guide/03-convenience-features.md:570-586 (Conditional<T, hasValue>)
// expectation: run=7 9
[noinline] void emit(int v) { printf("%d\n", v); }

void main()
{
    Conditional<int, true> a = 7; Conditional<int, false> b;
    if (let x = a) emit(x); else emit(8);
    if (let y = b) emit(y); else emit(9);
}

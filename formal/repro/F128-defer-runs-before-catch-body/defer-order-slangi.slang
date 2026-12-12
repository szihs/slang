// defer_after_catch_try_before_defer
// documents: spec/statements-defer.md:35-40
// expectation: run=0 300 100 400
[noinline] void emit(int v) { printf("%d\n", v); }

enum EA { A1 }
int fa(int x) throws EA { if (x > 0) throw EA.A1; return x; }
void main()
{
    do { emit(try fa(0)); defer emit(100); emit(try fa(1)); emit(2); }
    catch (e : EA) { emit(300); }
    emit(400);
}

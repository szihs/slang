// Command (from this folder): timeout 60 slangc defer-order-after-catch.slang -target exe -o d.exe -Xgenericcpp -I<slang checkout>/include && ./d.exe
// Expected: 0 300 100 400 (statements-defer.md:35-38: deferred statements of the do body run after the catch body). Observed: 0 100 300 400.
[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
int fa(int x) throws EA { if (x > 0) throw EA.A1; return x; }
void t(int x, int y)
{
    do
    {
        emit(try fa(x));
        defer emit(100);
        emit(try fa(y));
        emit(2);
    }
    catch (e : EA) { emit(300); }
    emit(400);
}
export __extern_cpp int main() { t(0, 1); return 0; }

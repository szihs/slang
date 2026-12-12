// Control for defer-order-after-catch.slang: the same function with the first `try fa(x)` replaced by emit(x).
// Command: slangi control-no-earlier-try.slang   -> 0 300 100 400 (the documented order)
[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
int fa(int x) throws EA { if (x > 0) throw EA.A1; return x; }
void t(int x, int y)
{
    do
    {
        emit(x);
        defer emit(100);
        emit(try fa(y));
        emit(2);
    }
    catch (e : EA) { emit(300); }
    emit(400);
}
void main() { t(0, 1); }

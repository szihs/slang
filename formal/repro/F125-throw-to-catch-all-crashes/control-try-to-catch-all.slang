[noinline] void emit(int v) { printf("%d\n", v); }
void f() throws int { throw 1; }
void main()
{
    do { try f(); } catch { emit(2); }
    emit(3);
}

[noinline] void emit(int v) { printf("%d\n", v); }
int f(int x) throws int { if (x > 0) throw 5; return x; }
void main()
{
    int v1 = 0;
    defer
    {
        do { v1 = try f(1); } catch (e : int) { v1 = e; }
        emit(v1);
    }
    emit(1);
}

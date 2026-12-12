[noinline] void emit(int v) { printf("%d\n", v); }
void main()
{
    do { throw 1; } catch (e : int) { emit(2); }
    emit(3);
}

[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
void main()
{
    emit(7);
    throw EA.A1;
}

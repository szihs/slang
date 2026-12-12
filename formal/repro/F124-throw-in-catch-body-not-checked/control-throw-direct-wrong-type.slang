[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
enum EB { B1 }
int g(int x) throws EB
{
    if (x > 0) throw EA.A1;
    return x;
}
void main()
{
    do { emit(try g(1)); } catch (e : EB) { emit(5); }
    emit(9);
}

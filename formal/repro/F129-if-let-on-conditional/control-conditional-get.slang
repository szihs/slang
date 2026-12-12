[noinline] void emit(int v) { printf("%d\n", v); }
void main()
{
    Conditional<int, true> a = 7; Conditional<int, false> b;
    if (let x = a.get()) emit(x); else emit(8);
    if (let y = b.get()) emit(y); else emit(9);
}

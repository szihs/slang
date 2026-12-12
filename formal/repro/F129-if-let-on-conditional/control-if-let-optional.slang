[noinline] void emit(int v) { printf("%d\n", v); }
void main()
{
    Optional<int> a = 7; Optional<int> b = none;
    if (let x = a) emit(x); else emit(8);
    if (let y = b) emit(y); else emit(9);
}

// Control for F110: the same lambda in a method that is not [mutating].
// Run:      slangi F110-control-non-mutating-method.slang
// Observed: error E30011 at `m = y`. The compiler rejects the assignment, as the user guide says.
[noinline] void emit(int v) { printf("%d\n", v); }
struct H
{
    int m;
    int run(int y0)
    {
        let f = (int y) => { m = y; return m; };
        return f(y0);
    }
}
void main()
{
    H h = { 3 };
    emit(h.run(7));
    emit(h.m);
}

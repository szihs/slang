// Control for F110: an assignment to a captured local variable inside a lambda.
// Run:      slangi F110-control-captured-local.slang
// Observed: error E30011 at `c = y`. The compiler rejects the assignment, as the user guide says.
[noinline] void emit(int v) { printf("%d\n", v); }
void main()
{
    int c = 3;
    let f = (int y) => { c = y; return c; };
    emit(f(7));
    emit(c);
}

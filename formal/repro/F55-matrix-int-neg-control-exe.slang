// Control for F55: unary minus on an int matrix compiles on the CPU target, because the C++
// prelude defines it with a separate macro (SLANG_MATRIX_INT_NEG_OP).
// Run:      slangc F55-matrix-int-neg-control-exe.slang -target exe -o p.exe, then run p.exe
// Observed: prints -1 -2 -3 -4 (dc29aa6389).
[noinline] int id(int x) { return x; }
export __extern_cpp int main()
{
    int2x2 m = int2x2(id(1), 2, 3, 4);
    int2x2 n = -m;
    printf("%d %d %d %d\n", n[0][0], n[0][1], n[1][0], n[1][1]);
    return 0;
}

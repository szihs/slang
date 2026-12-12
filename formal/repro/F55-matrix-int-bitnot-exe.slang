// F55: `~` on an int matrix goes through the same incorrect macro (SLANG_MATRIX_UNARY_OP) as `-` on
// a float matrix, and does not compile on the CPU target.
// Run:      slangc F55-matrix-int-bitnot-exe.slang -target exe -o p.exe
// Observed: error : no member named 'rows' in 'Vector<int, 2>' (dc29aa6389).
// Expected: p.exe prints -2 -3 -4 -5.
[noinline] int id(int x) { return x; }
export __extern_cpp int main()
{
    int2x2 m = int2x2(id(1), 2, 3, 4);
    int2x2 n = ~m;
    printf("%d %d %d %d\n", n[0][0], n[0][1], n[1][0], n[1][1]);
    return 0;
}

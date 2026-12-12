// slangi: determinant() aborts.
// Run:      slangi F24-slangi-determinant-unimplemented.slang
// Observed: error E99997 "unimplemented: VM bytecode gen for inst". -target exe prints -2.
// Mac debug build at 986e2f3d82 and Linux release build at ea72807df1.
[noinline] void emit(int v) { printf("%d\n", v); }
[noinline] int id(int x) { return x; }
export __extern_cpp int main()
{
    float2x2 f = float2x2(float(id(1)), 2, 3, 4);
    emit(int(determinant(f)));
    return 0;
}

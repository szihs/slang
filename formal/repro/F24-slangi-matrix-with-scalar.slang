// slangi: arithmetic between a matrix and a scalar is wrong (F24, which was found on vectors).
// Run:      slangi F24-slangi-matrix-with-scalar.slang
// Observed: 1 1 1 2 0 1 0   Expected (and -target exe prints): 1 6 12 2 8 1 -2
// Mac debug build at 986e2f3d82 and Linux release build at ea72807df1.
[noinline] void emit(int v) { printf("%d\n", v); }
[noinline] int id(int x) { return x; }
export __extern_cpp int main()
{
    int3x4 m = int3x4(id(2), 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24);
    m /= 2;
    emit(m[0][0]); emit(m[1][1]); emit(m[2][3]);
    float2x2 f = float2x2(float(id(1)), 2, 3, 4);
    float2x2 g = f * 2;
    emit(int(g[0][0])); emit(int(g[1][1]));
    float2x2 h = 2 - f;
    emit(int(h[0][0])); emit(int(h[1][1]));
    return 0;
}

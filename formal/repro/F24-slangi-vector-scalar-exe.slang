// The same program as F24-slangi-vector-scalar.slang, with `export __extern_cpp int main()` so that it also builds
// as a native executable: slangc F24-slangi-vector-scalar-exe.slang -target exe -o p.exe, then run p.exe.
// slangi gives the same output for this file as for F24-slangi-vector-scalar.slang (dc29aa6389).
// slangi: arithmetic between a vector and a scalar is wrong.
// Run:      slangi F24-slangi-vector-scalar.slang
// Observed: int3(1,2,3) * 4 gives (4, -421732666, 710500700); expected (4, 8, 12). Same on arm64 and x86-64.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

int id(int x) { int r = 0; for (int i = 0; i < 1; i++) r = x; return r; }
export __extern_cpp int main()
{
    int3 a = int3(1,2,3);
    int3 v1 = a * 4;
    printf("const scalar rhs: %d %d %d\n", v1.x, v1.y, v1.z);
    int k = id(4);
    int3 v2 = a * k;
    printf("var scalar rhs:   %d %d %d\n", v2.x, v2.y, v2.z);
    int3 v3 = 4 * a;
    printf("const scalar lhs: %d %d %d\n", v3.x, v3.y, v3.z);
    int3 v4 = a + 10;
    printf("add const:        %d %d %d\n", v4.x, v4.y, v4.z);
    float3 f = float3(1,2,3) * 2.0;
    printf("float const:      %f %f %f\n", f.x, f.y, f.z);
    int3 b = int3(id(1), id(2), id(3));
    int3 v5 = b * 4;
    printf("runtime vec * 4:  %d %d %d\n", v5.x, v5.y, v5.z);
    int3 v6 = b * int3(4);
    printf("runtime vec * int3(4): %d %d %d\n", v6.x, v6.y, v6.z);
    return 0;
}

// The spec allows 1 to 4 rows and columns; the user guide says 2 to 4; only D3D targets accept 1.
// Run:      slangc F93-one-row-matrix-rejected.slang -target exe -o x
// Observed: error E39999 "matrices with 1 column or row are not supported by the current code generation
//           target" (also for float3x1, and on cpp, spirv, glsl, metal, wgsl). `vector<float,1>` works
//           everywhere.
// Documents: spec types-vector-and-matrix.md:7, :119-120 (range [1, 4]);
//           docs/user-guide/02-conventional-features.md:93 and :103 ("from 2 to 4 (inclusive)").
// Mac debug build at 986e2f3d82.
[noinline] void emit(int v) { printf("%d\n", v); }
export __extern_cpp int main()
{
    float1x3 m = float1x3(1, 2, 3);
    emit(int(m[0][2]));
    return 0;
}

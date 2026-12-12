// `vector` and `matrix` without arguments are float4 and float4x4 as types, but cannot be constructed or cast to.
// Run:      slangc F93-default-vector-constructor.slang -target exe -o x
// Observed: error E39999 "could not specialize generic for arguments of type (int, int, int, int)";
//           `(vector)2.0f` and `(matrix)2.0f` give the same error with (float). `vector v = float4(...)`
//           and `matrix m;` compile. DXC accepts all of these forms.
// Spec:     types-vector-and-matrix.md:9 and :122 (defaults `float`, `4` and `float`, `4`, `4`).
// Mac debug build at 986e2f3d82.
[noinline] void emit(int v) { printf("%d\n", v); }
export __extern_cpp int main()
{
    vector v = vector(1, 2, 3, 4);
    emit(int(v.x));
    return 0;
}

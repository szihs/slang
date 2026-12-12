// Observation: vector<T,4> with matrix<T,2,2> gives a different error from other vector/matrix pairs.
// Run:      slangc obs-vector4-matrix2x2-diagnostic.slang -target spirv-asm -stage compute -entry main
// Observed: line 3: warning E40021 (deprecated generic-parameter-count tie-breaker), then E30019 with a note
//           that an explicit conversion is possible. Line 4: E39999 no overload for +.
// Cause (read only): the explicit vector<T,4> <-> matrix<T,2,2> initializers at core.meta.slang:2650-2665.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1. Same result on both.
// Not a regression test yet.

void t(vector<int,4> v, matrix<int,2,2> m, vector<int,3> v3)
{
    let a = v + m;
    let b = v3 + m;
}
void main() {}

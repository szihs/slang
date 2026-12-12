// Two spec pages disagree on matrix operators, and the compiler follows neither completely.
// Run:      slangc F37-matrix-operators-spec-contradiction.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed: m * 2 has type matrix<float,2,2>; m * m has type matrix<float,2,2>;
//           m * v is error E39999 "no overload for '*'".
// Spec:     expressions-operators.md:371-375: matrix/scalar operators apply per element, and
//           "matrix/matrix and matrix/vector multiplication are special, and they follow the
//           matrix multiplication rules". types-vector-and-matrix.md:151 and :160: both operands
//           must be matrices of the same dimensions, and `*` is element-wise (use mul()).
// Compiler at 986e2f3d82 (Mac debug) and ea72807df1 (Linux release): same result. Not a regression test yet.

struct Z_ {};
void t(float2x2 m, float2 v)
{
    Z_ a = m * 2;
    Z_ b = m * m;
    Z_ c = m * v;
}
void main() {}

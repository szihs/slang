// Scalar to matrix conversion does not follow the element conversion, unlike scalar to vector.
// Run:      slangc F34-scalar-to-matrix-conversion.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed: float2x2 b = h   -> error E30019 (half to float is a recommended conversion; float2 a = h is accepted)
//           half2x2 d = f    -> silent narrowing (half2 c = f warns E30081)
//           int16_t2x2 g = i -> silent narrowing (int16_t2 e = i warns E30081)
//           float2x2 k = u   -> error E30019
// Spec:     expressions-conversions.md:258 and :260 allow scalar T -> matrix<T> and
//           matrix<T> -> matrix<U>; it does not say whether the two compose.
// Source:   only specific initializers exist: core.meta.slang:2400-2402, 2594-2610, 2636-2642.
// Compiler at 986e2f3d82 (Mac debug) and ea72807df1 (Linux release): same result. Not a regression test yet.

void t(half h, float f, int i, uint u)
{
    float2   a = h;
    float2x2 b = h;
    half2    c = f;
    half2x2  d = f;
    int16_t2   e = i;
    int16_t2x2 g = i;
    float2x2 k = u;
}
void main() {}

// `?:` with a matrix and a scalar takes the matrix element type and narrows the scalar silently.
// Run:      slangc F51-select-matrix-scalar-narrows.slang -target spirv-asm -stage compute -entry main
// Observed (the Z_ assignments make the compiler print each type):
//   c ? vector<int16_t,3> : int   -> vector<int,3>        (widens, like arithmetic)
//   c ? matrix<int16_t,2,2> : int -> matrix<int16_t,2,2>  (int narrowed to int16_t; no E30081)
//   matrix<int16_t,2,2> + int     -> matrix<int,2,2>
//   c ? vector<half,3> : float    -> vector<float,3>
//   c ? matrix<half,2,2> : float  -> matrix<half,2,2>
//   c ? matrix<float,2,2> : half  -> E39999 no overload (the vector form is accepted)
// The SPIR-V for the int16 case contains `OpSConvert %short %i`. Same cause as F34.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1. Same result on both.
// Not a regression test yet.

struct Z_ {};
void t(bool c, int i, vector<int16_t,3> v, matrix<int16_t,2,2> m, float f, vector<half,3> hv, matrix<half,2,2> hm)
{
    Z_ a = c ? v : i;
    Z_ b = c ? m : i;
    Z_ d = m + i;
    Z_ e = c ? hv : f;
    Z_ g = c ? hm : f;
    Z_ h = c ? matrix<float,2,2>(0) : half(1);
}
void main() {}

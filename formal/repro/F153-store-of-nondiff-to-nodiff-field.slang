// R9b: E41031 "derivative is lost" for a store into a no_diff field of a value that carries no
// derivative: fd(2.0) (constant argument) and fd(x1) with x1 a no_diff parameter. h.m = gn(x0) is
// accepted although gn(x0) is computed from x0. Same checker, slang-ir-check-differentiability.cpp.
// Run: slangi R9b-store-of-nondiff-to-nodiff-field.slang
struct H : IDifferentiable { no_diff float m; float o; };
[Differentiable] float fd(float y) { return y * y; }
[Differentiable] float f(float x0, no_diff float x1) { H h; h.m = fd(x1); h.o = x0; return h.o + h.m; }
void main() { let r = fwd_diff(f)(diffPair(2.0, 1.0), 3.0); printf("%f %f\n", r.p, r.d); }

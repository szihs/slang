// R9a: E41022 for a call to a non-differentiable function whose argument carries no derivative.
// guide 07-autodiff.md:793-806 (no_diff call) and types.md:381: the error is about a derivative that
// would be lost; detach(x), a no_diff parameter, and gi(1) carry none. The checker
// (shouldCallImpliesNoDiff, slang-ir-check-differentiability.cpp:136-173) only asks whether the
// argument is a compile-time constant.
// Run: slangi R9a-nondiff-call-on-detached-arg.slang   (each body alone gives E41022; gn(2.0) is accepted)
float gn(float y) { return 2.0 * y; }
[Differentiable] float f1(float x0) { return x0 + gn(detach(x0)); }
[Differentiable] float f2(float x0, no_diff float x1) { return x0 + gn(x1); }
void main() { printf("%f %f\n", fwd_diff(f1)(diffPair(2.0, 1.0)).d, fwd_diff(f2)(diffPair(2.0, 1.0), 3.0).d); }

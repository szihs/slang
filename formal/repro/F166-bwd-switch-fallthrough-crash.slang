// bwd_diff of a function whose `switch` has a case that falls through into the next case stops
// the compiler.
// Run:      slangc <file> -target hlsl -entry main -stage compute -o out.hlsl     (also cpp, spirv)
// Observed: debug build: error E99997, assert failure slang-ir-autodiff-transpose.cpp(200):
//           nextRevBlock->getTerminator() == nullptr. Release build, and debug build with
//           SLANG_ASSERT=release-assert-only: segmentation fault (exit status 139).  (dc29aa6389)
// Expected: the derivative (f = x*x + x for n == 0, df/dx = 2x + 1 = 5 at x = 2), or a diagnostic.
// fwd_diff of the same function compiles. The user guide (02-conventional-features.md) says that
// this form of fall-through is "unsupported"; the compiler accepts it without bwd_diff.
[Differentiable]
float f(float x, int n) {
  float r = x;
  switch (n) {
  case 0: r = r * x;
  case 1: r = r + x; break;
  }
  return r;
}
[shader("compute")][numthreads(1,1,1)] void main(uniform RWStructuredBuffer<float> o) { var p = diffPair(2.0); bwd_diff(f)(p, 0, 1.0); o[0]=p.d; }

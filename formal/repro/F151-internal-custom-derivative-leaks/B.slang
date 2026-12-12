// R12: run from this folder: slangi B.slang (prints 100: internal f_bwd used outside A); slangi B3.slang (E30600).
// guide :463: "if sin_bwd was internal, then sin is considered differentiable only within the module".
// Run from this folder: slangi B.slang
import A;
[Differentiable] float useB(float x) { return f(x); }   // expected: E41022 (f not differentiable here)
void main() { var p = diffPair(3.0); bwd_diff(useB)(p, 1.0); printf("%f\n", p.d); }

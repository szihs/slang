module A;
internal void f_bwd(inout DifferentialPair<float> x, float dr) { x = diffPair(x.p, 100.0 * dr); }
[BackwardDerivative(f_bwd)]
public float f(float x) { return x * x; }
[Differentiable] public float insideA(float x) { return f(x); }

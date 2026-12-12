// `discard` in a differentiable function that the program differentiates gives an internal error
// with no explanation.
// Run:      slangc <file> -target hlsl -entry main -stage fragment -o out.hlsl    (also spirv, glsl, metal)
// Observed: "internal error[E99999]: Slang internal compiler error" at `discard`, exit status 2,
//           on both builds.                                                 (dc29aa6389)
// Expected: a diagnostic that names the restriction, or code that discards.
// Without bwd_diff, or without [Differentiable], the program compiles.
[Differentiable] float f(float x) { if (x < 0.0) discard; return x * x; }
[shader("fragment")] float4 main(float4 p : SV_Position) : SV_Target { var dp = diffPair(p.x); bwd_diff(f)(dp, 1.0); return float4(dp.d); }

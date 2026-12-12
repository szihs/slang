// Compute-shader form of float-mod-operator-ice.slang.
// slangc float-mod-operator-ice-cs.slang -target spirv -entry computeMain -stage compute -o m.spv
RWStructuredBuffer<float> outBuf;
[Differentiable] float g(float x) { return x % 2.0; }
[numthreads(1,1,1)] void computeMain() { var p = diffPair(outBuf[0]); bwd_diff(g)(p, 1.0); outBuf[1] = p.d; }

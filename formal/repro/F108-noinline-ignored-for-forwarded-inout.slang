// The rule behind F108 in its smallest form: on SPIR-V a [noinline] function is inlined when the
// caller passes on its own inout parameter.
// Run:      slangc F108-noinline-ignored-for-forwarded-inout.slang -target spirv-asm -entry computeMain -stage compute -o x.spvasm ; grep -c "OpFunction " x.spvasm
// Observed: 2 functions (`f` is inlined into `run`); -target glsl keeps 3. Same on Linux and on the July build.
RWStructuredBuffer<uint> inBuf; RWStructuredBuffer<uint> outBuf;
[noinline] uint f(uint x, uint y, inout uint s) { for (uint i = 0u; i < (x & 3u); i++) { s ^= y; if (y == 5u) return i; } s++; return x; }
[noinline] void run(uint a0, inout uint s) { uint t = f(a0, 2u, s); s = t; }
[numthreads(1,1,1)] void computeMain() { uint s = 0u; run(inBuf[0], s); outBuf[0] = s; }

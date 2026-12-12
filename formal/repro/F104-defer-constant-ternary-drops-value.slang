// A deferred assignment whose value is `?:` with a constant condition and a run-time `?:` operand
// is lost: every text target reads a value that was never emitted, and SPIR-V output crashes.
// Run:      slangc F104-defer-constant-ternary-drops-value.slang -target hlsl -entry computeMain -stage compute -o x.hlsl
//           slangc F104-defer-constant-ternary-drops-value.slang -target spirv -entry computeMain -stage compute -o x.spv
// Observed: hlsl, glsl, metal, wgsl and cpp exit 0; the body is `outBuf_0[int(0)] = _S1;` and
//           `_S1` is never declared (DXC: "use of undeclared identifier '_S1'").
//           -target spirv ends with a segmentation fault (exit 139), with or without -g, also
//           with SLANG_ASSERT=release-assert-only, on the Linux release build ("dumped core")
//           and on the July build.
// Expected: outBuf[0] is 3 when inBuf[1] > 2, else 4 (statements-defer.md: the deferred
//           statement runs at the end of its scope).
// Mac debug build at 986e2f3d82.
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)]
void computeMain()
{
    uint v = inBuf[0];
    {
        defer v = false ? 1u : (inBuf[1] > 2u ? 3u : 4u);
    }
    outBuf[0] = v;
}

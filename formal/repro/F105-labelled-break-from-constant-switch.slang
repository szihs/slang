// A labelled `break` out of a `switch` on a constant, from inside an inner loop, stops the compiler.
// Run:      slangc F105-labelled-break-from-constant-switch.slang -target hlsl -entry computeMain -stage compute -o x.hlsl
// Observed: error[E99997] "assert failure: slang-dictionary.h(325): The key already exists in
//           Dictionary", exit 3, for hlsl, spirv, cpp and glsl; the same on the Linux release
//           build and on the July build. With SLANG_ASSERT=release-assert-only on the Mac debug
//           build the text targets report E52000 "multi-level break not supported" and
//           -target spirv writes a module that spirv-val rejects ("exits the selection ...
//           but not via a structured exit"). A switch on a run-time value compiles.
// Expected: the program compiles; statements-break-and-continue.md allows a labelled break out
//           of any enclosing breakable statement.
//           Public issue #8685 (closed 2025-12-03) had the same assert from another shape.
// Mac debug build at 986e2f3d82.
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)]
void computeMain()
{
    uint v = inBuf[1];
    do { S9: switch (0u) { case 0u: do { if (inBuf[0] >= v) break S9; } while (false); v += 1u; } } while (false);
    outBuf[0] = v;
}

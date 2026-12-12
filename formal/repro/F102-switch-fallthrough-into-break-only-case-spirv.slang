// SPIR-V: a case with statements that falls through into a case that is empty or only `break`
// gives a module that spirv-val rejects.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc F102-switch-fallthrough-into-break-only-case-spirv.slang -target spirv -entry computeMain -stage compute -o x.spv
// Observed: "error: line 47: Case construct that targets '6[%6]' has invalid branch to block '8[%8]'
//           (not another case construct, corresponding merge, outer loop merge or outer loop continue)".
//           Same on the Linux release build at ea72807df1 and on the July build a9c6ff78e4.
//           GLSL, HLSL through DXC, Metal and C++ output are accepted.
// Documents: spec statements-switch.md:49-52 "Slang allows fall-throughs"; user guide
//           02-conventional-features.md:530 "all other forms of fall through are unsupported".
//           The compiler gives no diagnostic. Public issue #7096 (open) is the same defect.
// Mac debug build at 986e2f3d82.
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)]
void computeMain()
{
    uint v = inBuf[0];
    switch (inBuf[1])
    {
    case 4:
        v += 1;
    case 3:
        break;
    }
    outBuf[0] = v;
}

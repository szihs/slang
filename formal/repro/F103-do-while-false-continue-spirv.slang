// SPIR-V: `do { if (c) continue; ... } while (false);` gives a module that spirv-val rejects.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc F103-do-while-false-continue-spirv.slang -target spirv -entry computeMain -stage compute -o x.spv
// Observed: "error: line 48: block <ID> 6 branches to the selection construct, but not to the
//           selection header <ID> 4". With a run-time loop condition the module is valid.
//           Same on the Linux release build and on the July build.
//           Public issue #7047 (open) has the same loop with a `break` added and says that
//           without the `break` there is no error; this file has no `break`.
// Mac debug build at 986e2f3d82.
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
[numthreads(1,1,1)]
void computeMain()
{
    uint v = inBuf[0];
    do
    {
        if (inBuf[1] == 3)
            continue;
        v++;
    } while (false);
    outBuf[0] = v;
}

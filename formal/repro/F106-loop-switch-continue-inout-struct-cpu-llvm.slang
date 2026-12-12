// cpu and llvm: a loop holding a `switch` where one case does `continue` and `default` falls out
// of the switch, in a function with an `inout` struct parameter, does not compile.
// Run:      slang-test tests/<dir>/F106-loop-switch-continue-inout-struct-cpu-llvm.slang   (file must sit under tests/)
// Observed: cpu: "use of undeclared identifier 'st_1'; did you mean 'st_0'?" from the C++ compiler;
//           llvm: error[E99997] "Unsupported value type for LLVM target, or referring to an
//           instruction that hasn't been emitted yet!"; vk passes with 22.
//           Same on the Linux release build. `slangc -target cpp` text for the same source compiles.
//           The repository's own record has the same C++ error from another shape
//           (llvm-cpu-switch-case-decl-undeclared-local: a local declared under one case and
//           used under a later one).
// Expected: 22.
// Mac debug build at 986e2f3d82.
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[7 2 9 4], stride=4):name=inBuf
//TEST_INPUT:ubuffer(data=[0], stride=4):out,name=outBuf
RWStructuredBuffer<uint> inBuf;
RWStructuredBuffer<uint> outBuf;
struct State { uint cnt; };
uint f0(uint y, inout State st)
{
    for (uint i = 0u; i < 3u; i++)
    {
        switch ((y + i) & 7u)
        {
        case 2u:
            continue;
        default:
            st.cnt += 1u;
        }
        st.cnt += 10u;
    }
    return 0u;
}
[numthreads(1,1,1)]
void computeMain()
{
    State st; st.cnt = 0u;
    f0(inBuf[1], st);
    outBuf[0] = st.cnt;
}
// CHECK: type: uint32_t
// CHECK-NEXT: 22

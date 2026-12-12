// Observation: the LLVM target on x86-64 traps (SIGFPE) on int8_t(-128) / int8_t(-1).
// Run:      slang-test -use-test-server tests/<dir>/obs-llvm-int8-min-div-traps.slang   (Linux)
// Observed: llvm: "server killed by signal 8"; cpu: -128 1. arm64 does not trap.
// Spec:     overflowing division is unspecified; basics-behavior.md lets a target make it
//           undefined and names only the C++ target.
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

// int8_t MIN / -1 at run time. Spec: overflowing division is unspecified (a value), not undefined.
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[-128 -1], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    gOut[0] = int(int8_t(gIn[0]) / int8_t(gIn[1]));
    gOut[1] = 1;
}
// CHECK: type: int32_t
// CHECK-NEXT: {{-?[0-9]+}}
// CHECK-NEXT: 1

// F90: the CPU targets obey -matrix-layout-column-major. The user guide says they ignore it.
// Run:      slang-test tests/<dir>/F90-cpu-llvm-option-column-major.slang   (file must sit under tests/;
//           the CHECK line never matches, so the actual output is kept)
// Observed: row-major option: 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 on cpu and llvm.
//           column-major option: 1 5 9 13 2 6 10 14 3 7 11 15 4 8 12 16 on cpu and llvm.
// Guide:    docs/user-guide/a1-01-matrix-layout.md: CPU/C++ targets ignore the layout mode, always row-major.
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-row-major
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-column-major
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-row-major
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-column-major
struct S { float4x4 m; };
//TEST_INPUT:cbuffer(data=[1.0 2.0 3.0 4.0 5.0 6.0 7.0 8.0 9.0 10.0 11.0 12.0 13.0 14.0 15.0 16.0]):name=cb
ConstantBuffer<S> cb;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[numthreads(1,1,1)] void computeMain()
{
    for (int r = 0; r < 4; r++)
        for (int c = 0; c < 4; c++)
            outB[r * 4 + c] = int(cb.m[r][c]);
}
// CHECK: NEVER_MATCHES

// The user guide says the CPU targets ignore the matrix layout mode; they honour it.
// Run:      slang-test tests/<dir>/F90-cpu-llvm-honor-column-major.slang   (file must sit under tests/;
//           the CHECK line never matches, so the actual output is kept)
// Observed: the `column_major float4x4` field filled with 1..16 reads back as
//           1 5 9 13 2 6 10 14 3 7 11 15 4 8 12 16 on cpu, llvm and vk, under every option. A plain
//           float4x3 in a structured buffer reads 1 5 9 2 6 10 ... on cpu with
//           -matrix-layout-column-major and 1 2 3 4 ... with -matrix-layout-row-major
//           (F05-llvm-structured-buffer-float3-row-stride.slang).
// Documents: docs/user-guide/a1-01-matrix-layout.md:20 "some targets *ignore* the matrix layout mode,
//           notably CUDA and CPU/C++" and :65 "for CUDA and C++/CPU targets Slang ignores the matrix
//           layout settings - the matrix layout is *always* `row-major`". The spec's
//           types-vector-and-matrix.md:194-195 says Slang does not support the `row_major` and
//           `column_major` modifiers; the compiler accepts and applies them.
// Mac debug build at 986e2f3d82.
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-row-major
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-column-major
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type 
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-row-major
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-column-major
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type 
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-row-major
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -xslang -matrix-layout-column-major
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type 
struct S { column_major float4x4 m; float4 pad[4]; };
//TEST_INPUT:cbuffer(data=[1.0 2.0 3.0 4.0 5.0 6.0 7.0 8.0 9.0 10.0 11.0 12.0 13.0 14.0 15.0 16.0 17.0 18.0 19.0 20.0 21.0 22.0 23.0 24.0 25.0 26.0 27.0 28.0 29.0 30.0 31.0 32.0 33.0 34.0 35.0 36.0 37.0 38.0 39.0 40.0 41.0 42.0 43.0 44.0 45.0 46.0 47.0 48.0 49.0 50.0 51.0 52.0 53.0 54.0 55.0 56.0 57.0 58.0 59.0 60.0 61.0 62.0 63.0 64.0]):name=cb
ConstantBuffer<S> cb;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[numthreads(1,1,1)] void computeMain() {
    outB[0] = int(cb.m[0][0]);
    outB[1] = int(cb.m[0][1]);
    outB[2] = int(cb.m[0][2]);
    outB[3] = int(cb.m[0][3]);
    outB[4] = int(cb.m[1][0]);
    outB[5] = int(cb.m[1][1]);
    outB[6] = int(cb.m[1][2]);
    outB[7] = int(cb.m[1][3]);
    outB[8] = int(cb.m[2][0]);
    outB[9] = int(cb.m[2][1]);
    outB[10] = int(cb.m[2][2]);
    outB[11] = int(cb.m[2][3]);
    outB[12] = int(cb.m[3][0]);
    outB[13] = int(cb.m[3][1]);
    outB[14] = int(cb.m[3][2]);
    outB[15] = int(cb.m[3][3]);
}
// CHECK: NEVER_MATCHES

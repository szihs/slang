// LLVM and CPU targets read the same structured-buffer bytes differently for 3-element matrix rows (F5's rule).
// Run:      slang-test tests/<dir>/F05-llvm-structured-buffer-float3-row-stride.slang   (file must sit under tests/;
//           the CHECK line never matches, so the actual output is kept)
// Observed: float4x3 filled with the words 1..64, row-major: cpu 1 2 3 4 5 6 7 8 9 10 11 12;
//           llvm and vk 1 2 3 5 6 7 9 10 11 13 14 15 (each row padded to 16 bytes).
//           Column-major: 1 5 9 2 6 10 3 7 11 4 8 12 on all three.
// Document: docs/user-guide/a1-01-matrix-layout.md:113 "More CPU-like targets such as CUDA and C++/CPU
//           do not have this restriction, and all elements are consecutive."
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
struct S {  float4x3 m; float4 pad[4]; };
//TEST_INPUT:ubuffer(data=[1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64], stride=4):name=sb
RWStructuredBuffer<S> sb;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[numthreads(1,1,1)] void computeMain() {
    outB[0] = asint(sb[0].m[0][0]);
    outB[1] = asint(sb[0].m[0][1]);
    outB[2] = asint(sb[0].m[0][2]);
    outB[3] = asint(sb[0].m[1][0]);
    outB[4] = asint(sb[0].m[1][1]);
    outB[5] = asint(sb[0].m[1][2]);
    outB[6] = asint(sb[0].m[2][0]);
    outB[7] = asint(sb[0].m[2][1]);
    outB[8] = asint(sb[0].m[2][2]);
    outB[9] = asint(sb[0].m[3][0]);
    outB[10] = asint(sb[0].m[3][1]);
    outB[11] = asint(sb[0].m[3][2]);
}
// CHECK: NEVER_MATCHES

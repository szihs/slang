// LLVM target: converting an int vector or matrix to bool keeps only the low bit.
// Run:      slang-test tests/<dir>/F88-llvm-int-to-bool-vector-low-bit.slang   (file must sit under tests/)
// Expected: 1 1 1 1 1 1 0  (inputs 2, -2, 1, 0: every non-zero value is true)
// Observed: llvm: 1 0 0 0 0 1 0 (2 and -2 become false in the vector and the matrix; the scalar is
//           right). cpu and vk: 1 1 1 1 1 1 0.
// Mac debug build at 986e2f3d82 and Linux release build at ea72807df1, same numbers.
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[2 -2 1 0], stride=4):name=inB
RWStructuredBuffer<int> inB;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[numthreads(1,1,1)]
void computeMain()
{
    int x = inB[0];
    bool s = bool(x);                                        // scalar
    bool2 v = bool2(int2(inB[0], inB[1]));                   // vector
    bool2x2 m = (bool2x2)int2x2(inB[0], inB[1], inB[2], inB[3]);   // matrix
    outB[0] = s ? 1 : 0;
    outB[1] = v.x ? 1 : 0; outB[2] = v.y ? 1 : 0;
    outB[3] = m[0][0] ? 1 : 0; outB[4] = m[0][1] ? 1 : 0; outB[5] = m[1][0] ? 1 : 0; outB[6] = m[1][1] ? 1 : 0;
}
// CHECK: type: int32_t
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 0

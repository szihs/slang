// LLVM target: writing one element of a bool matrix clears other elements.
// Run:      slang-test tests/<dir>/F89-llvm-bool-matrix-element-write.slang   (file must sit under tests/)
// Expected: 1 1 1 1 1 1 1  (every element is true before and after the writes)
// Observed: llvm: 1 1 1 1 0 1 0 (after `m[1][0] = t`, m[0][1] and m[1][1] read false).
//           cpu and vk: 1 1 1 1 1 1 1.
// Mac debug build at 986e2f3d82 and Linux release build at ea72807df1, same numbers.
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[1 0 0 0 0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[numthreads(1,1,1)]
void computeMain()
{
    bool t = outB[0] != 0;                       // true, read at run time
    bool3 v = bool3(t, t, t);
    v[1] = t;
    bool2x2 m = bool2x2(t, t, t, t);
    m[1][0] = t;
    outB[0] = v.x ? 1 : 0; outB[1] = v.y ? 1 : 0; outB[2] = v.z ? 1 : 0;
    outB[3] = m[0][0] ? 1 : 0; outB[4] = m[0][1] ? 1 : 0; outB[5] = m[1][0] ? 1 : 0; outB[6] = m[1][1] ? 1 : 0;
}
// CHECK: type: int32_t
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1

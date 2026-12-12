// F89, new form: on the LLVM target a bool vector written element by element in a function other
// than the entry point and returned keeps only element 0.
// Run:      slang-test tests/<dir>/F89-llvm-bool-vector-built-in-callee.slang   (file must sit under tests/)
// Observed: llvm: 1 0 0 | 1 1 1 | 1 2 3   (bars added here); cpu and vk: 1 1 1 | 1 1 1 | 1 2 3.
//           `return bool3(a, b, c)` is right, and an int3 built the same way is right.
//           Same on the Linux release build at ea72807df1.
//           This is what makes slang.functional's vector `map` and `generate` wrong on LLVM
//           whenever the result is bool (25 of 510 generated programs).
// Mac debug build at 986e2f3d82.
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[1 2 3], stride=4):name=inBuf
RWStructuredBuffer<int> inBuf;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0], stride=4):out,name=outBuf
RWStructuredBuffer<int> outBuf;
bool3 mk() { bool3 r = bool3(false, false, false); r[1] = inBuf[1] > 0; r[2] = inBuf[2] > 0; r[0] = true; return r; }
bool3 mk2() { return bool3(inBuf[0] > 0, inBuf[1] > 0, inBuf[2] > 0); }
int3 mki() { int3 r = int3(0, 0, 0); r[1] = inBuf[1]; r[2] = inBuf[2]; r[0] = 1; return r; }
[numthreads(1, 1, 1)]
void computeMain()
{
    let a = mk();
    let b = mk2();
    let c = mki();
    outBuf[0] = int(a[0]); outBuf[1] = int(a[1]); outBuf[2] = int(a[2]);
    outBuf[3] = int(b[0]); outBuf[4] = int(b[1]); outBuf[5] = int(b[2]);
    outBuf[6] = c[0]; outBuf[7] = c[1]; outBuf[8] = c[2];
}
// CHECK: type: int32_t
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 1
// CHECK-NEXT: 2
// CHECK-NEXT: 3

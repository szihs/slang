// The compute form of F39-bit-field-narrow-backing-exe.slang.
// Run:      slang-test tests/<dir>/F39-bit-field-narrow-backing.slang   (file must sit under tests/)
// Observed: cpu prints 21 2 2 30 and fails; llvm and vk pass (-3 -2 2 -2). Same on the Linux
//           release build at ea72807df1 (cpu fails with 21 2 2 30; llvm and NVIDIA vk pass).
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=outBuf
RWStructuredBuffer<int> outBuf;
struct S16 { int16_t a : 3; int16_t b : 2; };
struct S8 { int8_t a : 2; uint8_t b : 3; };
[numthreads(1, 1, 1)]
void computeMain()
{
    S16 s = {};
    s.a = -3;
    s.b = -2;
    S8 t = {};
    t.a = 2;
    t.b = 7;
    outBuf[0] = s.a;
    outBuf[1] = s.b;
    outBuf[2] = t.b - 5;
    outBuf[3] = t.a;
}
// CHECK: type: int32_t
// CHECK-NEXT: -3
// CHECK-NEXT: -2
// CHECK-NEXT: 2
// CHECK-NEXT: -2

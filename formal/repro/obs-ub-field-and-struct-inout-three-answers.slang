// Observation, not a finding: fs(s.x, s) with both parameters inout is undefined by the documents,
// and the targets give three answers.
// Run:      slang-test tests/<dir>/obs-ub-field-and-struct-inout-three-answers.slang   (file must sit under tests/)
// Observed: Mac: cpu 18 18, llvm 18 9, vk 9 9. Linux release build: cpu 18 18, llvm 18 18, vk 9 9.
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[4 1], stride=4):name=inBuf
RWStructuredBuffer<uint> inBuf;
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=outBuf
RWStructuredBuffer<uint> outBuf;
struct S { uint x; uint y; }
void fs(inout uint fx, inout S s) { fx = fx + 5u; s.x = s.x * 2u; s.y = fx; }
[numthreads(1,1,1)]
void computeMain()
{
    S s; s.x = inBuf[0]; s.y = inBuf[1];
    fs(s.x, s);
    outBuf[0] = s.x; outBuf[1] = s.y;
}
// CHECK: type: uint32_t
// CHECK-NEXT: 18
// CHECK-NEXT: 18

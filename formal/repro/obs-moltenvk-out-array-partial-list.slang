// Observation, not counted: MoltenVK returns 0 0 for an array filled from a partial list and copied
// to an `out` array parameter. cpu, llvm, Metal through Slang, slangi and exe give 55 1; the SPIR-V
// passes spirv-val; the Linux NVIDIA driver passes this test.
// Run:      slang-test tests/<dir>/obs-moltenvk-out-array-partial-list.slang   (file must sit under tests/)
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=outBuf
RWStructuredBuffer<int> outBuf;
[noinline] void make(out int o[2])
{
    int t[2] = { 52 };
    o = t;
}
[numthreads(1, 1, 1)]
void computeMain()
{
    int v[2];
    make(v);
    outBuf[0] = v[0] + 3;
    outBuf[1] = v[1] + 1;
}
// CHECK: type: int32_t
// CHECK-NEXT: 55
// CHECK-NEXT: 1

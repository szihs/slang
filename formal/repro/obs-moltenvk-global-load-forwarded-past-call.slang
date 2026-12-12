// Observation, not a finding: on the Mac, Vulkan gives 707 for f(g, bump()) where bump() changes g.
// Run:      slang-test tests/<dir>/obs-moltenvk-global-load-forwarded-past-call.slang   (file must sit under tests/)
// Observed: Mac vk (MoltenVK): 707 7. cpu: 307 7. Linux vk (NVIDIA): 307 7. Slang's SPIR-V loads g
//           before the call; the SPIR-V to MSL translation inside MoltenVK moves the load after it.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[3], stride=4):name=inBuf
RWStructuredBuffer<uint> inBuf;
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=outBuf
RWStructuredBuffer<uint> outBuf;
static uint g;
uint bump() { g = g * 2u + 1u; return g; }
uint f(uint a, uint d) { return a * 100u + d; }
[numthreads(1,1,1)]
void computeMain()
{
    g = inBuf[0];
    outBuf[0] = f(g, bump());
    outBuf[1] = g;
}
// CHECK: type: uint32_t
// CHECK-NEXT: 307
// CHECK-NEXT: 7

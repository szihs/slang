// F48, run-time form: read back the bits of a half NaN constant and of a half NaN made at run time.
// Run:      slang-test tests/<dir>/F48-half-nan-constant-bits.slang   (file must sit under tests/)
// Expected: 32256 32256 (0x7E00, a quiet half NaN, for both values).
// Observed (Mac debug build at dc29aa6389): vk with -O1 (the slangc default level): 31745 32256;
//           llvm: 32257 32256; cpu: 32256 32256. 31745 is 0x7C01, a signaling NaN.
// The constant 0.0f / 0.0f is folded in the compiler; inF[0] holds the float bits 0x7FC00000.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -Xslang -O1
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[2143289344], stride=4):name=inF
RWStructuredBuffer<uint> inF;
//TEST_INPUT:ubuffer(data=[0 0], stride=4):out,name=outB
RWStructuredBuffer<uint> outB;
[numthreads(1, 1, 1)]
void computeMain()
{
    half k = half(0.0f / 0.0f);               // NaN constant
    half r = half(bit_cast<float>(inF[0]));   // NaN at run time
    outB[0] = uint(bit_cast<uint16_t>(k));
    outB[1] = uint(bit_cast<uint16_t>(r));
}
// CHECK: type: uint32_t
// CHECK-NEXT: 32256
// CHECK-NEXT: 32256

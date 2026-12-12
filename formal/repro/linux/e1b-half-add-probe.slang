// Probe for e1-aligned-store.slang: t.b came out as 0x4505 instead of 0x4500.
// Checks half(4.0) + half(1.0) with the input from a buffer, with no pointers.
// CHECK lines hold the documented result (0x4500 = 17664).
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[17408], stride=4):name=gIn
RWStructuredBuffer<uint> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<uint> gOut;
[numthreads(1, 1, 1)]
void computeMain()
{
    half h = asfloat16(uint16_t(gIn[0]));
    gOut[0] = uint(asuint16(h + half(1.0)));
    gOut[1] = uint(asuint16(h + half(1.0f)));
    gOut[2] = uint(asuint16(half(float(h) + 1.0f)));
}
// CHECK: type: uint32_t
// CHECK-NEXT: 17664
// CHECK-NEXT: 17664
// CHECK-NEXT: 17664

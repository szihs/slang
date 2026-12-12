// Probe for e1-aligned-store.slang: reads T.b (expected 0x4400 = 17408) from a
// device pointer with a plain load and with loadAligned<8>, and adds half(1.0)
// (expected 0x4500 = 17664). CHECK lines hold the documented result.
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
struct T { half3 a; half b; }
//TEST_INPUT: set src = ubuffer(data=[1073757184 16896 17408 0], stride=4);
uniform uint* src;
//TEST_INPUT: set dst = out ubuffer(data=[0 0 0 0 0], stride=4);
uniform uint* dst;
[numthreads(1, 1, 1)]
void computeMain()
{
    T p = *((T*)src);
    T q = loadAligned<8>((T*)src);
    dst[0] = uint(asuint16(p.b));
    dst[1] = uint(asuint16(q.b));
    dst[2] = uint(asuint16(p.b + half(1.0)));
    dst[3] = uint(asuint16(q.b + half(1.0)));
    dst[4] = src[2];
}
// CHECK: type: uint32_t
// CHECK-NEXT: 17408
// CHECK-NEXT: 17408
// CHECK-NEXT: 17664
// CHECK-NEXT: 17664
// CHECK-NEXT: 17408

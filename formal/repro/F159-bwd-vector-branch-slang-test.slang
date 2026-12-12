// Run: slang-test <this file under tests/>. targets=vk passes; targets=cpu and targets=llvm print 1 1 0 2 0 0.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0], stride=4):out,name=outBuf
RWStructuredBuffer<float> outBuf;
[Differentiable]
float3 f(float a, float b)
{
    float3 p = float3(a, b, 0.0);
    float3 w = float3(0.0, 0.0, 0.0);
    w.x = p.x;
    w.y = p.y;
    if (w.x < 0.0)
        p.x = w.y;
    return p;
}
[numthreads(1,1,1)]
void computeMain()
{
    let r = fwd_diff(f)(diffPair(-2.0, 0.0), diffPair(5.0, 1.0));
    outBuf[0] = r.d.x; outBuf[1] = r.d.y;
    var a = diffPair(-2.0); var b = diffPair(5.0);
    bwd_diff(f)(a, b, float3(1.0, 0.0, 0.0));
    outBuf[2] = a.d; outBuf[3] = b.d;
    var a2 = diffPair(-2.0); var b2 = diffPair(5.0);
    bwd_diff(f)(a2, b2, float3(0.0, 1.0, 0.0));
    outBuf[4] = a2.d; outBuf[5] = b2.d;
}
// CHECK: type: float
// CHECK-NEXT: 1.000000
// CHECK-NEXT: 1.000000
// CHECK-NEXT: 0.000000
// CHECK-NEXT: 1.000000
// CHECK-NEXT: 0.000000
// CHECK-NEXT: 1.000000

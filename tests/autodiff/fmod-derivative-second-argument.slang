//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type

// `fmod(x, y)` is `x - y * trunc(x / y)`, so its derivative is 1 in `x` and `-trunc(x / y)` in `y`.
// At (7, 2.5) the value is 2 and the quotient is 2, so the derivative in `y` is -2. At (-7, 2.5)
// the quotient is -2, so the derivative in `y` is 2. Forward mode and reverse mode give the same
// derivatives, and a vector goes through the same rule one element at a time.

[Differentiable]
float remainder(float x, float y)
{
    return fmod(x, y);
}

[Differentiable]
float2 remainder2(float2 x, float2 y)
{
    return fmod(x, y);
}

//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):out,name=outputBuffer
RWStructuredBuffer<float> outputBuffer;

[numthreads(1, 1, 1)]
void computeMain()
{
    // CHECK: 2.0
    outputBuffer[0] = remainder(7.0, 2.5);

    // CHECK-NEXT: 1.0
    outputBuffer[1] = fwd_diff(remainder)(diffPair(7.0, 1.0), diffPair(2.5, 0.0)).d;

    // CHECK-NEXT: -2.0
    outputBuffer[2] = fwd_diff(remainder)(diffPair(7.0, 0.0), diffPair(2.5, 1.0)).d;

    // CHECK-NEXT: 2.0
    outputBuffer[3] = fwd_diff(remainder)(diffPair(-7.0, 0.0), diffPair(2.5, 1.0)).d;

    var x = diffPair(7.0, 0.0);
    var y = diffPair(2.5, 0.0);
    bwd_diff(remainder)(x, y, 1.0);

    // CHECK-NEXT: 1.0
    outputBuffer[4] = x.d;

    // CHECK-NEXT: -2.0
    outputBuffer[5] = y.d;

    let d = fwd_diff(remainder2)(
        diffPair(float2(9.75, 7.0), float2(0.0, 0.0)),
        diffPair(float2(0.5, 2.5), float2(1.0, 1.0))).d;

    // CHECK-NEXT: -19.0
    outputBuffer[6] = d.x;

    // CHECK-NEXT: -2.0
    outputBuffer[7] = d.y;
}

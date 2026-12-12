// CUDA/OptiX: the miss shader reads and writes the payload field b at byte 6; the prelude copies the
// payload with memcpy(sizeof(Payload)), and in the C++ struct b is at byte 8.
// Run:      slangc F04-cuda-half3-payload.slang -target cuda -entry missMain -stage miss -line-directive-mode none -o miss.cu
//           slangc F04-cuda-half3-payload.slang -target cuda -entry rayGenMain -stage raygeneration -line-directive-mode none -o rg.cu
// Observed: miss.cu writes b with optixSetPayload_1 (high 16 bits, byte 6). rg.cu calls optixTrace(..., &p_0),
//           and the prelude packs the payload with memcpy. Not run: no OptiX device.
// Upstream master dc29aa6389.
struct Payload { half3 a; half b; }
uniform RaytracingAccelerationStructure gScene;
RWStructuredBuffer<float> gOut;

[shader("miss")]
void missMain(inout Payload payload)
{
    payload.a = half3(1.0h, 2.0h, 3.0h);
    payload.b = 4.0h;
}

[shader("raygeneration")]
void rayGenMain()
{
    RayDesc ray = { float3(0, 0, 0), 0.0, float3(0, 0, 1), 100.0 };
    Payload p = { half3(0.0h, 0.0h, 0.0h), 0.0h };
    TraceRay(gScene, 0, 0xff, 0, 1, 0, ray, p);
    gOut[0] = float(p.b);
}

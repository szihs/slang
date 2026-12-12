// Control for e2-optix-payload.slang: same flow with a float payload whose IR
// and C++ layouts agree.
//TEST:COMPARE_COMPUTE_EX(targets=cuda, filecheck-buffer=CHECK):-rt -output-using-type -compute-dispatch 1,1,1

//TEST_INPUT: set scene = AccelerationStructure
uniform RaytracingAccelerationStructure scene;

//TEST_INPUT:ubuffer(data=[1.0 2.0 3.0 4.0], stride=4):name=gIn
RWStructuredBuffer<float> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):name=gOutput,out
RWStructuredBuffer<float> gOutput;

struct P { float3 a; float b; }

[shader("miss")]
void missNull(inout P p)
{
    gOutput[0] = p.a.x;
    gOutput[1] = p.a.y;
    gOutput[2] = p.a.z;
    gOutput[3] = p.b;
    p.a.x = p.a.x + 10.0;
    p.b = p.b + 10.0;
}

[shader("raygeneration")]
void raygenMain()
{
    P p;
    p.a = float3(gIn[0], gIn[1], gIn[2]);
    p.b = gIn[3];
    RayDesc ray;
    ray.Origin = float3(0, 0, 0);
    ray.Direction = float3(0, 0, 1);
    ray.TMin = 0.0f;
    ray.TMax = 1e4f;
    TraceRay(scene, RAY_FLAG_NONE, 0, 0, 1, 0, ray, p);
    gOutput[4] = p.a.x;
    gOutput[5] = p.a.y;
    gOutput[6] = p.a.z;
    gOutput[7] = p.b;
}
// CHECK: type: float
// CHECK-NEXT: 1.0
// CHECK-NEXT: 2.0
// CHECK-NEXT: 3.0
// CHECK-NEXT: 4.0
// CHECK-NEXT: 11.0
// CHECK-NEXT: 2.0
// CHECK-NEXT: 3.0
// CHECK-NEXT: 14.0

// F4 site slang-ir-legalize-varying-params.cpp: OptiX payload registers. The
// raygen shader packs the payload with the prelude's PayloadRegisters<P>
// (memcpy of sizeof(P)); the miss shader reads and writes the registers at
// offsets from the IR CUDA layout rule. The instance mask 0 makes every ray
// miss. render-test binds a miss shader named missNull.
// CHECK lines hold the documented result.
//TEST:COMPARE_COMPUTE_EX(targets=cuda, filecheck-buffer=CHECK):-rt -output-using-type -compute-dispatch 1,1,1

//TEST_INPUT: set scene = AccelerationStructure
uniform RaytracingAccelerationStructure scene;

//TEST_INPUT:ubuffer(data=[1.0 2.0 3.0 4.0], stride=4):name=gIn
RWStructuredBuffer<float> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):name=gOutput,out
RWStructuredBuffer<float> gOutput;

struct P { half3 a; half b; }

[shader("miss")]
void missNull(inout P p)
{
    // What the miss shader sees: expected 1 2 3 4.
    gOutput[0] = float(p.a.x);
    gOutput[1] = float(p.a.y);
    gOutput[2] = float(p.a.z);
    gOutput[3] = float(p.b);
    p.a.x = p.a.x + half(10.0);
    p.b = p.b + half(10.0);
}

[shader("raygeneration")]
void raygenMain()
{
    P p;
    p.a = half3(half(gIn[0]), half(gIn[1]), half(gIn[2]));
    p.b = half(gIn[3]);
    RayDesc ray;
    ray.Origin = float3(0, 0, 0);
    ray.Direction = float3(0, 0, 1);
    ray.TMin = 0.0f;
    ray.TMax = 1e4f;
    TraceRay(scene, RAY_FLAG_NONE, 0, 0, 1, 0, ray, p);
    // What the raygen shader gets back: expected 11 2 3 14.
    gOutput[4] = float(p.a.x);
    gOutput[5] = float(p.a.y);
    gOutput[6] = float(p.a.z);
    gOutput[7] = float(p.b);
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

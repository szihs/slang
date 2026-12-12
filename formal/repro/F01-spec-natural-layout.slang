// Spec natural layout: prose and numbered algorithm differ. Struct T1 { double d; uint8_t a; uint8_t b; }.
// Run:      slangc F01-spec-natural-layout.slang -target spirv -o x.spv -reflection-json x.json   (read the field offsets of T1)
// Observed: Compiler: b at offset 9 (follows the prose). The numbered algorithm in types-struct.md gives 16.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

struct T0 { float3 a; float b; }
struct T1 { double d; uint8_t a; uint8_t b; }
struct S
{
    float f0;
    T0 f1;
    float3 f2[2];
    float f3;
    T1 f4;
    float3x3 f5;
    float f6;
}
ConstantBuffer<S> gCB;
RWStructuredBuffer<S> gSB;
RWStructuredBuffer<float> gOut;

[shader("compute")]
[numthreads(1,1,1)]
void computeMain()
{
    gOut[0] = gCB.f0 + gCB.f1.b + gCB.f2[1].x + gCB.f3 + float(gCB.f4.b) + gCB.f5[2][2] + gCB.f6
            + gSB[0].f0 + gSB[0].f1.b + gSB[0].f2[1].x + gSB[0].f3 + float(gSB[0].f4.b) + gSB[0].f5[2][2] + gSB[0].f6;
}

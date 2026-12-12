// raytracing_lss: any-hit needs the LSS capability, closest-hit does not.
// Run:      slangc F17-lss-stage-asymmetry.slang -target spirv -entry anyHitMain -stage anyhit -o a.spv   (then -entry closestHitMain -stage closesthit)
// Observed: any-hit: E41012 spvRayTracingLinearSweptSpheresGeometryNV. closest-hit: clean.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

// `raytracing_lss` (slang-capabilities.capdef) is
//     raytracing_anyhit_closesthit | spvRayTracingLinearSweptSpheresGeometryNV
// Both the any-hit and the closest-hit entry below call a function that
// requires it, on SPIR-V, without the LSS capability on the command line.
// Any reading of the definition treats the two stages the same way.
struct Payload { float4 color; };

[require(raytracing_lss)]
void needsLss() {}

[shader("anyhit")]
void anyHitMain(inout Payload p, BuiltInTriangleIntersectionAttributes a)
{
    needsLss();
}

[shader("closesthit")]
void closestHitMain(inout Payload p, BuiltInTriangleIntersectionAttributes a)
{
    needsLss();
}

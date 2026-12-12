// dst() has no implementation for SPIR-V, GLSL, Metal or host C++: hlsl.meta.slang:11189 declares it with no
// body and no target intrinsic, so only HLSL works. No autodiff needed (the derivative uses __dst_impl,
// diff.meta.slang:2765-2777, but the primal call stays dst()). The user guide lists dst as differentiable
// (07-autodiff.md:996).
// SLANG_RUN_SPIRV_VALIDATION=1 slangc dst-no-impl.slang -target spirv -entry computeMain -stage compute -o d.spv
//   -> error[E29000]: snippet parsing failed ... unable to parse target intrinsic snippet: dst
// slangc dst-no-impl.slang -target metal -entry computeMain -stage compute -o d.metal   (emits a call to dst(); the
//   Metal compiler: use of undeclared identifier 'dst'); -target glsl: glslangValidator 'dst' no matching function;
// -target exe: clang "use of undeclared identifier 'dst'".
RWStructuredBuffer<float> outBuf;
[numthreads(1,1,1)] void computeMain()
{
    float4 r = dst(float4(outBuf[0], 2, 3, 4), float4(5, 6, 7, outBuf[1]));
    outBuf[0] = r.x + r.y + r.z + r.w;
}

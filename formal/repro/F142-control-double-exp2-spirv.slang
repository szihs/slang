// Control for F142: exp2 of a double gives valid SPIR-V. The core module converts the value to
// float, uses GLSL.std.450 Exp2 on the float, and converts the result back to double.
// SLANG_RUN_SPIRV_VALIDATION=1 slangc F142-control-double-exp2-spirv.slang -target spirv -entry computeMain -stage compute -o e.spv
RWStructuredBuffer<double> buf;
[numthreads(1, 1, 1)] void computeMain() { buf[0] = exp2(buf[1]); }

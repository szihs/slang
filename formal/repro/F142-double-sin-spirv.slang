// sin() of a double is emitted as GLSL.std.450 Sin with a 64-bit result, which SPIR-V does not allow
// (GLSL.std.450 Sin takes only 16- or 32-bit floats); no autodiff involved. Slang gives no diagnostic
// of its own; spirv-val (SLANG_RUN_SPIRV_VALIDATION=1) rejects the module.
// SLANG_RUN_SPIRV_VALIDATION=1 slangc double-sin-spirv.slang -target spirv -entry computeMain -stage compute -o d.spv
RWStructuredBuffer<double> buf;
[numthreads(1, 1, 1)] void computeMain() { buf[0] = sin(buf[1]); }

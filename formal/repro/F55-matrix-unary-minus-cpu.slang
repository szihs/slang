//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
// Unary minus on a matrix does not compile on the CPU target. The C++ prelude writes
// `result[i].rows[i][j]` where `result.rows[i][j]` is meant (prelude/slang-cpp-types-core.h:629,
// in SLANG_MATRIX_UNARY_OP). The CUDA prelude has its own, correct, macro.
// Observed at 986e2f3d82 (Mac) and ea72807df1 (Linux): cpu FAILED with
//   slang-cpp-types-core.h(677): error : no member named 'rows' in 'Vector<float, 2>'
// llvm, vk and cuda pass; slangi prints -1 -2 -3 -4.
// Public issue: shader-slang/slang#14185 (open). Found here by running generated programs through
// the Lean IR interpreter, slangi and a native executable.
//TEST_INPUT:ubuffer(data=[1.0 2.0 3.0 4.0], stride=4):name=input
RWStructuredBuffer<float> input;
//TEST_INPUT:ubuffer(data=[0 0 0 0], stride=4):out,name=outputBuffer
RWStructuredBuffer<float> outputBuffer;

[numthreads(1, 1, 1)]
void computeMain()
{
    float2x2 m = float2x2(input[0], input[1], input[2], input[3]);
    float2x2 n = -m;
    outputBuffer[0] = n[0][0];
    outputBuffer[1] = n[0][1];
    outputBuffer[2] = n[1][0];
    outputBuffer[3] = n[1][1];
    // CHECK: -1
    // CHECK-NEXT: -2
    // CHECK-NEXT: -3
    // CHECK-NEXT: -4
}

// transpose() of a bool matrix is invalid SPIR-V.
// Run:      SLANG_RUN_SPIRV_VALIDATION=1 slangc F87-bool-matrix-transpose-spirv.slang -target spirv -o x.spv
// Observed: "error: line 50: Expected Result Type to be a matrix type
//             %40 = OpTranspose %_arr_v2bool_int_3 %36" then internal error E99999 "Validation of
//           generated SPIR-V failed". Bool matrices are arrays of vectors in SPIR-V, and OpTranspose
//           needs a matrix. GLSL, Metal and WGSL get a helper function instead and compile; HLSL too.
// Mac debug build at 986e2f3d82 and Linux release build at ea72807df1.
RWStructuredBuffer<int> o;
[numthreads(1,1,1)] void main() { bool2x3 b = bool2x3(o[0]!=0, o[1]!=0, true, false, o[2]!=0, true); bool3x2 t = transpose(b); o[0] = t[2][0] ? 1 : 0; o[1] = t[0][1] ? 1 : 0; }

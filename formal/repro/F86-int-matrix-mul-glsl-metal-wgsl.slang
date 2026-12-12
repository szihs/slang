// mul() on an integer (or bool) matrix gives invalid GLSL, Metal and WGSL.
// Run:      slangc F86-int-matrix-mul-glsl-metal-wgsl.slang -target glsl -entry computeMain -stage compute -o x.glsl && glslangValidator --target-env vulkan1.2 -S comp x.glsl
// Observed: slangc exits 0 and writes `ivec2 a_0 = (((ivec3(1, 0, 1)) * (_S2)));` where `_S2` is
//           `ivec3 _S2[2]`. glslang: "no operation '*' exists that takes a left-hand operand of type
//           'const 3-component vector of int' and a right operand of type 'temp 2-element array of
//           highp 3-component vector of int'". -target metal writes `int3(...) * (_S3)` with
//           `array<int3, int(2)> _S3` (Metal: "cannot convert between vector and non-scalar values");
//           -target wgsl writes `vec3<i32>(...) * (_S2)` with `_S2 : array<vec3<i32>, i32(2)>`.
//           -target spirv validates and -target hlsl compiles with DXC.
// Expected: a = (4, 10), b = (5, 7, 9), c = (14 32; 32 77) (Lean: Slang.Matrix.mulMV, mulVM, mul).
// Cause:    these targets lower integer and bool matrices to arrays of vectors, and the integer mul
//           overloads in hlsl.meta.slang still emit `($1 * $0)` for them.
// Mac debug build at 986e2f3d82 and Linux release build at ea72807df1 (glslang on both).
//TEST_INPUT:ubuffer(data=[1 2 3 4 5 6], stride=4):name=inB
RWStructuredBuffer<int> inB;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
[numthreads(1,1,1)] void computeMain()
{
    int2x3 m = int2x3(inB[0], inB[1], inB[2], inB[3], inB[4], inB[5]);   // rows (1 2 3), (4 5 6)
    int2 a = mul(m, int3(1, 0, 1));          // (4, 10)
    int3 b = mul(int2(1, 1), m);             // (5, 7, 9)
    int2x2 c = mul(m, transpose(m));         // (14 32; 32 77)
    outB[0] = a.x; outB[1] = a.y; outB[2] = b.x; outB[3] = b.y; outB[4] = b.z;
    outB[5] = c[0][0]; outB[6] = c[0][1]; outB[7] = c[1][1];
}

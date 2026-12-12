// Part B7b: sign() on int8/int16/int64.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[-128 -32768 0 -2147483648 0 256], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(int(sign(int8_t(gIn[0])))));
    put(i, int(int(sign(int16_t(gIn[1])))));
    put(i, int(int(sign(int64_t((uint64_t(uint(gIn[3])) << 32) | uint64_t(uint(gIn[2])))))));
    put(i, int(int(sign(int64_t((uint64_t(uint(gIn[5])) << 32) | uint64_t(uint(gIn[4])))))));
    put(i, int(int(sign(int8_t(-128)))));
    put(i, int(int(sign(int16_t(-32768)))));
    put(i, int(int(sign((int64_t(-9223372036854775807ll) - 1ll)))));
    put(i, int(int(sign(int64_t(1099511627776ll)))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

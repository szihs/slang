// Part B6: mixed signed/unsigned comparison, min/max/clamp/sign/abs; run-time half then literal half.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[-1 1 -1 1 -1 -1 -1 1 -1 1 -1 1 0 -1 -1 1 -1 1 255 -1 -1 1 -1 1 -5 3 -128 127 -128 127 255 1 -32768 1 65535 2 0 -2147483648 0 0 -1 1 5 10 0 -5 10 0 20 10 0 5 10 0 5 10 0 -5 0 10 -128 -1 1 200 1 100 -2147483648 -5 0 -2147483648 -1], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(int(int(gIn[0]) < uint(gIn[1]))));
    put(i, int(int(int(gIn[2]) > uint(gIn[3]))));
    put(i, int(int(int(gIn[4]) == uint(gIn[5]))));
    put(i, int(int(int8_t(gIn[6]) < uint8_t(gIn[7]))));
    put(i, int(int(int16_t(gIn[8]) < uint16_t(gIn[9]))));
    put(i, int(int(int(gIn[10]) < uint64_t((uint64_t(uint(gIn[12])) << 32) | uint64_t(uint(gIn[11]))))));
    put(i, int(int(int64_t((uint64_t(uint(gIn[14])) << 32) | uint64_t(uint(gIn[13]))) < uint(gIn[15]))));
    put(i, int(int(int8_t(gIn[16]) < uint(gIn[17]))));
    put(i, int(int(uint8_t(gIn[18]) == int8_t(gIn[19]))));
    put(i, int(int(min(int(gIn[20]), uint(gIn[21])))));
    put(i, int(int(max(int(gIn[22]), uint(gIn[23])))));
    put(i, int(min(int(gIn[24]), int(gIn[25]))));
    put(i, int(int(max(int8_t(gIn[26]), int8_t(gIn[27])))));
    put(i, int(int(min(int8_t(gIn[28]), int8_t(gIn[29])))));
    put(i, int(int(min(uint8_t(gIn[30]), uint8_t(gIn[31])))));
    put(i, int(int(max(int16_t(gIn[32]), int16_t(gIn[33])))));
    put(i, int(int(min(uint16_t(gIn[34]), uint16_t(gIn[35])))));
    put(i, int(int(min(int64_t((uint64_t(uint(gIn[37])) << 32) | uint64_t(uint(gIn[36]))), int64_t((uint64_t(uint(gIn[39])) << 32) | uint64_t(uint(gIn[38])))) >> 32)));
    put(i, int(int(max(uint(gIn[40]), uint(gIn[41])))));
    put(i, int(clamp(int(gIn[42]), int(gIn[43]), int(gIn[44]))));
    put(i, int(clamp(int(gIn[45]), int(gIn[46]), int(gIn[47]))));
    put(i, int(clamp(int(gIn[48]), int(gIn[49]), int(gIn[50]))));
    put(i, int(int(clamp(uint(gIn[51]), uint(gIn[52]), uint(gIn[53])))));
    put(i, int(int(clamp(int8_t(gIn[54]), int8_t(gIn[55]), int8_t(gIn[56])))));
    put(i, int(clamp(int(gIn[57]), int(gIn[58]), int(gIn[59]))));
    put(i, int(int(clamp(int8_t(gIn[60]), int8_t(gIn[61]), int8_t(gIn[62])))));
    put(i, int(int(clamp(uint8_t(gIn[63]), uint8_t(gIn[64]), uint8_t(gIn[65])))));
    put(i, int(int(abs(int(gIn[66])))));
    put(i, int(int(abs(int(gIn[67])))));
    put(i, int(int(abs(int64_t((uint64_t(uint(gIn[69])) << 32) | uint64_t(uint(gIn[68])))) >> 32)));
    put(i, int(int(abs(uint(gIn[70])))));
    put(i, int(int(int(-1) < 1u)));
    put(i, int(int(int(-1) > 1u)));
    put(i, int(int(int(-1) == 4294967295u)));
    put(i, int(int(int8_t(-1) < uint8_t(1))));
    put(i, int(int(int16_t(-1) < uint16_t(1))));
    put(i, int(int(int(-1) < uint64_t(1ull))));
    put(i, int(int(int64_t(-1ll) < 1u)));
    put(i, int(int(int8_t(-1) < 1u)));
    put(i, int(int(uint8_t(255) == int8_t(-1))));
    put(i, int(int(min(int(-1), 1u))));
    put(i, int(int(max(int(-1), 1u))));
    put(i, int(min(int(-5), int(3))));
    put(i, int(int(max(int8_t(-128), int8_t(127)))));
    put(i, int(int(min(int8_t(-128), int8_t(127)))));
    put(i, int(int(min(uint8_t(255), uint8_t(1)))));
    put(i, int(int(max(int16_t(-32768), int16_t(1)))));
    put(i, int(int(min(uint16_t(65535), uint16_t(2)))));
    put(i, int(int(min((int64_t(-9223372036854775807ll) - 1ll), int64_t(0ll)) >> 32)));
    put(i, int(int(max(4294967295u, 1u))));
    put(i, int(clamp(int(5), int(10), int(0))));
    put(i, int(clamp(int(-5), int(10), int(0))));
    put(i, int(clamp(int(20), int(10), int(0))));
    put(i, int(int(clamp(5u, 10u, 0u))));
    put(i, int(int(clamp(int8_t(5), int8_t(10), int8_t(0)))));
    put(i, int(clamp(int(-5), int(0), int(10))));
    put(i, int(int(clamp(int8_t(-128), int8_t(-1), int8_t(1)))));
    put(i, int(int(clamp(uint8_t(200), uint8_t(1), uint8_t(100)))));
    put(i, int(int(abs((-2147483647 - 1)))));
    put(i, int(int(abs(int(-5)))));
    put(i, int(int(abs((int64_t(-9223372036854775807ll) - 1ll)) >> 32)));
    put(i, int(int(abs(4294967295u))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

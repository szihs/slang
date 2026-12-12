// Part B1: / and % with negative operands and MIN/-1; run-time half then literal half.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[-7 2 -7 2 7 -2 7 -2 -7 -2 -7 -2 -128 -1 -128 -1 -7 2 -7 2 7 -2 7 -2 -7 -2 -7 -2 -32768 -1 -32768 -1 -7 2 -7 2 7 -2 7 -2 -7 -2 -7 -2 -2147483648 -1 -2147483648 -1 -7 -1 2 0 -7 -1 2 0 7 0 -2 -1 7 0 -2 -1 -7 -1 -2 -1 -7 -1 -2 -1 0 -2147483648 -1 -1 0 -2147483648 -1 -1 -7 2 -7 2 249 2 65529 10], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(int8_t(gIn[0]) / int8_t(gIn[1])));
    put(i, int(int8_t(gIn[2]) % int8_t(gIn[3])));
    put(i, int(int8_t(gIn[4]) / int8_t(gIn[5])));
    put(i, int(int8_t(gIn[6]) % int8_t(gIn[7])));
    put(i, int(int8_t(gIn[8]) / int8_t(gIn[9])));
    put(i, int(int8_t(gIn[10]) % int8_t(gIn[11])));
    put(i, int(int8_t(gIn[12]) / int8_t(gIn[13])));
    put(i, int(int8_t(gIn[14]) % int8_t(gIn[15])));
    put(i, int(int16_t(gIn[16]) / int16_t(gIn[17])));
    put(i, int(int16_t(gIn[18]) % int16_t(gIn[19])));
    put(i, int(int16_t(gIn[20]) / int16_t(gIn[21])));
    put(i, int(int16_t(gIn[22]) % int16_t(gIn[23])));
    put(i, int(int16_t(gIn[24]) / int16_t(gIn[25])));
    put(i, int(int16_t(gIn[26]) % int16_t(gIn[27])));
    put(i, int(int16_t(gIn[28]) / int16_t(gIn[29])));
    put(i, int(int16_t(gIn[30]) % int16_t(gIn[31])));
    put(i, int(int(gIn[32]) / int(gIn[33])));
    put(i, int(int(gIn[34]) % int(gIn[35])));
    put(i, int(int(gIn[36]) / int(gIn[37])));
    put(i, int(int(gIn[38]) % int(gIn[39])));
    put(i, int(int(gIn[40]) / int(gIn[41])));
    put(i, int(int(gIn[42]) % int(gIn[43])));
    put(i, int(int(gIn[44]) / int(gIn[45])));
    put(i, int(int(gIn[46]) % int(gIn[47])));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[49])) << 32) | uint64_t(uint(gIn[48]))) / int64_t((uint64_t(uint(gIn[51])) << 32) | uint64_t(uint(gIn[50])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[53])) << 32) | uint64_t(uint(gIn[52]))) % int64_t((uint64_t(uint(gIn[55])) << 32) | uint64_t(uint(gIn[54])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[57])) << 32) | uint64_t(uint(gIn[56]))) / int64_t((uint64_t(uint(gIn[59])) << 32) | uint64_t(uint(gIn[58])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[61])) << 32) | uint64_t(uint(gIn[60]))) % int64_t((uint64_t(uint(gIn[63])) << 32) | uint64_t(uint(gIn[62])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[65])) << 32) | uint64_t(uint(gIn[64]))) / int64_t((uint64_t(uint(gIn[67])) << 32) | uint64_t(uint(gIn[66])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[69])) << 32) | uint64_t(uint(gIn[68]))) % int64_t((uint64_t(uint(gIn[71])) << 32) | uint64_t(uint(gIn[70])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[73])) << 32) | uint64_t(uint(gIn[72]))) / int64_t((uint64_t(uint(gIn[75])) << 32) | uint64_t(uint(gIn[74])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[77])) << 32) | uint64_t(uint(gIn[76]))) % int64_t((uint64_t(uint(gIn[79])) << 32) | uint64_t(uint(gIn[78])))));
    put(i, int(uint(gIn[80]) / uint(gIn[81])));
    put(i, int(uint(gIn[82]) % uint(gIn[83])));
    put(i, int(uint8_t(gIn[84]) / uint8_t(gIn[85])));
    put(i, int(uint16_t(gIn[86]) % uint16_t(gIn[87])));
    put(i, int(int8_t(-7) / int8_t(2)));
    put(i, int(int8_t(-7) % int8_t(2)));
    put(i, int(int8_t(7) / int8_t(-2)));
    put(i, int(int8_t(7) % int8_t(-2)));
    put(i, int(int8_t(-7) / int8_t(-2)));
    put(i, int(int8_t(-7) % int8_t(-2)));
    put(i, int(int8_t(-128) / int8_t(-1)));
    put(i, int(int8_t(-128) % int8_t(-1)));
    put(i, int(int16_t(-7) / int16_t(2)));
    put(i, int(int16_t(-7) % int16_t(2)));
    put(i, int(int16_t(7) / int16_t(-2)));
    put(i, int(int16_t(7) % int16_t(-2)));
    put(i, int(int16_t(-7) / int16_t(-2)));
    put(i, int(int16_t(-7) % int16_t(-2)));
    put(i, int(int16_t(-32768) / int16_t(-1)));
    put(i, int(int16_t(-32768) % int16_t(-1)));
    put(i, int(int(-7) / int(2)));
    put(i, int(int(-7) % int(2)));
    put(i, int(int(7) / int(-2)));
    put(i, int(int(7) % int(-2)));
    put(i, int(int(-7) / int(-2)));
    put(i, int(int(-7) % int(-2)));
    put(i, int((-2147483647 - 1) / int(-1)));
    put(i, int((-2147483647 - 1) % int(-1)));
    put64(i, uint64_t(int64_t(-7ll) / int64_t(2ll)));
    put64(i, uint64_t(int64_t(-7ll) % int64_t(2ll)));
    put64(i, uint64_t(int64_t(7ll) / int64_t(-2ll)));
    put64(i, uint64_t(int64_t(7ll) % int64_t(-2ll)));
    put64(i, uint64_t(int64_t(-7ll) / int64_t(-2ll)));
    put64(i, uint64_t(int64_t(-7ll) % int64_t(-2ll)));
    put64(i, uint64_t((int64_t(-9223372036854775807ll) - 1ll) / int64_t(-1ll)));
    put64(i, uint64_t((int64_t(-9223372036854775807ll) - 1ll) % int64_t(-1ll)));
    put(i, int(4294967289u / 2u));
    put(i, int(4294967289u % 2u));
    put(i, int(uint8_t(249) / uint8_t(2)));
    put(i, int(uint16_t(65529) % uint16_t(10)));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

// Part B5d: double<->int conversions; run-time half then literal half.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[-1073741824 1105615371 1887437 -1042284544 0 1106103653 0 -1075838976 0 -1074790400 0 2146959360 0 2146435072 -1757453248 1138762247 -798530048 -1008735427 339255552 1139751323 0 -1074790400 0 2146959360 1 2097152 3 2097152 -1 2147483647 -1 -1 2049 -2147483648], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(int(asdouble(uint(gIn[0]), uint(gIn[1])))));
    put(i, int(int(asdouble(uint(gIn[2]), uint(gIn[3])))));
    put(i, int(uint(asdouble(uint(gIn[4]), uint(gIn[5])))));
    put(i, int(uint(asdouble(uint(gIn[6]), uint(gIn[7])))));
    put(i, int(uint(asdouble(uint(gIn[8]), uint(gIn[9])))));
    put(i, int(int(asdouble(uint(gIn[10]), uint(gIn[11])))));
    put(i, int(uint(asdouble(uint(gIn[12]), uint(gIn[13])))));
    put64(i, uint64_t(int64_t(asdouble(uint(gIn[14]), uint(gIn[15])))));
    put64(i, uint64_t(int64_t(asdouble(uint(gIn[16]), uint(gIn[17])))));
    put64(i, uint64_t(uint64_t(asdouble(uint(gIn[18]), uint(gIn[19])))));
    put64(i, uint64_t(uint64_t(asdouble(uint(gIn[20]), uint(gIn[21])))));
    put64(i, uint64_t(int64_t(asdouble(uint(gIn[22]), uint(gIn[23])))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(int64_t((uint64_t(uint(gIn[25])) << 32) | uint64_t(uint(gIn[24])))))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(int64_t((uint64_t(uint(gIn[27])) << 32) | uint64_t(uint(gIn[26])))))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(int64_t((uint64_t(uint(gIn[29])) << 32) | uint64_t(uint(gIn[28])))))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(uint64_t((uint64_t(uint(gIn[31])) << 32) | uint64_t(uint(gIn[30])))))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(uint64_t((uint64_t(uint(gIn[33])) << 32) | uint64_t(uint(gIn[32])))))));
    put(i, int(int(3000000000.0l)));
    put(i, int(int(-2147483648.9l)));
    put(i, int(uint(4000000000.0l)));
    put(i, int(uint(-0.5l)));
    put(i, int(uint(-1.0l)));
    put(i, int(int((0.0l / 0.0l))));
    put(i, int(uint((1.0l / 0.0l))));
    put64(i, uint64_t(int64_t(9.3e+18l)));
    put64(i, uint64_t(int64_t(-9.2e+18l)));
    put64(i, uint64_t(uint64_t(1.8e+19l)));
    put64(i, uint64_t(uint64_t(-1.0l)));
    put64(i, uint64_t(int64_t((0.0l / 0.0l))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(int64_t(9007199254740993ll)))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(int64_t(9007199254740995ll)))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(int64_t(9223372036854775807ll)))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(uint64_t(18446744073709551615ull)))));
    put64(i, uint64_t(bit_cast<uint64_t>(double(uint64_t(9223372036854777857ull)))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

// Part A3b: 32/64-bit only (the CPU prelude lacks 8/16-bit versions).
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[0 0 1 1 -2147483648 -2147483648 -1 -1 0 0 0 0 1 0 1 0 0 -2147483648 0 -2147483648 -1 -1 -1 -1 0 0 1 1 -2147483648 -2147483648 0 0 0 0 1 0 1 0 0 -2147483648 0 -2147483648 0 1 0 1 0 256 0 256 0 -1 0 -1 0 -1 0 -1 0 1 0 1 1 1 -2147483648 1 0 0 1 0 -1 1 0 0 0], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(firstbithigh(int(gIn[0]))));
    put(i, int(firstbitlow(int(gIn[1]))));
    put(i, int(firstbithigh(int(gIn[2]))));
    put(i, int(firstbitlow(int(gIn[3]))));
    put(i, int(firstbithigh(int(gIn[4]))));
    put(i, int(firstbitlow(int(gIn[5]))));
    put(i, int(firstbithigh(int(gIn[6]))));
    put(i, int(firstbitlow(int(gIn[7]))));
    put(i, int(firstbithigh(int64_t((uint64_t(uint(gIn[9])) << 32) | uint64_t(uint(gIn[8]))))));
    put(i, int(firstbitlow(int64_t((uint64_t(uint(gIn[11])) << 32) | uint64_t(uint(gIn[10]))))));
    put(i, int(firstbithigh(int64_t((uint64_t(uint(gIn[13])) << 32) | uint64_t(uint(gIn[12]))))));
    put(i, int(firstbitlow(int64_t((uint64_t(uint(gIn[15])) << 32) | uint64_t(uint(gIn[14]))))));
    put(i, int(firstbithigh(int64_t((uint64_t(uint(gIn[17])) << 32) | uint64_t(uint(gIn[16]))))));
    put(i, int(firstbitlow(int64_t((uint64_t(uint(gIn[19])) << 32) | uint64_t(uint(gIn[18]))))));
    put(i, int(firstbithigh(int64_t((uint64_t(uint(gIn[21])) << 32) | uint64_t(uint(gIn[20]))))));
    put(i, int(firstbitlow(int64_t((uint64_t(uint(gIn[23])) << 32) | uint64_t(uint(gIn[22]))))));
    put(i, int(firstbithigh(uint(gIn[24]))));
    put(i, int(firstbitlow(uint(gIn[25]))));
    put(i, int(firstbithigh(uint(gIn[26]))));
    put(i, int(firstbitlow(uint(gIn[27]))));
    put(i, int(firstbithigh(uint(gIn[28]))));
    put(i, int(firstbitlow(uint(gIn[29]))));
    put(i, int(firstbithigh(uint64_t((uint64_t(uint(gIn[31])) << 32) | uint64_t(uint(gIn[30]))))));
    put(i, int(firstbitlow(uint64_t((uint64_t(uint(gIn[33])) << 32) | uint64_t(uint(gIn[32]))))));
    put(i, int(firstbithigh(uint64_t((uint64_t(uint(gIn[35])) << 32) | uint64_t(uint(gIn[34]))))));
    put(i, int(firstbitlow(uint64_t((uint64_t(uint(gIn[37])) << 32) | uint64_t(uint(gIn[36]))))));
    put(i, int(firstbithigh(uint64_t((uint64_t(uint(gIn[39])) << 32) | uint64_t(uint(gIn[38]))))));
    put(i, int(firstbitlow(uint64_t((uint64_t(uint(gIn[41])) << 32) | uint64_t(uint(gIn[40]))))));
    put(i, int(firstbithigh(uint64_t((uint64_t(uint(gIn[43])) << 32) | uint64_t(uint(gIn[42]))))));
    put(i, int(firstbitlow(uint64_t((uint64_t(uint(gIn[45])) << 32) | uint64_t(uint(gIn[44]))))));
    put(i, int(firstbithigh(uint64_t((uint64_t(uint(gIn[47])) << 32) | uint64_t(uint(gIn[46]))))));
    put(i, int(firstbitlow(uint64_t((uint64_t(uint(gIn[49])) << 32) | uint64_t(uint(gIn[48]))))));
    put(i, int(firstbithigh(uint64_t((uint64_t(uint(gIn[51])) << 32) | uint64_t(uint(gIn[50]))))));
    put(i, int(firstbitlow(uint64_t((uint64_t(uint(gIn[53])) << 32) | uint64_t(uint(gIn[52]))))));
    put(i, int(firstbithigh(int64_t((uint64_t(uint(gIn[55])) << 32) | uint64_t(uint(gIn[54]))))));
    put(i, int(firstbitlow(int64_t((uint64_t(uint(gIn[57])) << 32) | uint64_t(uint(gIn[56]))))));
    put(i, int(firstbithigh(int64_t((uint64_t(uint(gIn[59])) << 32) | uint64_t(uint(gIn[58]))))));
    put(i, int(firstbitlow(int64_t((uint64_t(uint(gIn[61])) << 32) | uint64_t(uint(gIn[60]))))));
    put(i, int(reversebits(uint(gIn[62]))));
    put(i, int(reversebits(int(gIn[63]))));
    put(i, int(reversebits(uint(gIn[64]))));
    put64(i, uint64_t(reversebits(uint64_t((uint64_t(uint(gIn[66])) << 32) | uint64_t(uint(gIn[65]))))));
    put64(i, uint64_t(reversebits(uint64_t((uint64_t(uint(gIn[68])) << 32) | uint64_t(uint(gIn[67]))))));
    put64(i, uint64_t(reversebits(uint64_t((uint64_t(uint(gIn[70])) << 32) | uint64_t(uint(gIn[69]))))));
    put64(i, uint64_t(reversebits(int64_t((uint64_t(uint(gIn[72])) << 32) | uint64_t(uint(gIn[71]))))));
    put64(i, uint64_t(reversebits(uint64_t((uint64_t(uint(gIn[74])) << 32) | uint64_t(uint(gIn[73]))))));
    put(i, int(firstbithigh(int(0))));
    put(i, int(firstbitlow(int(0))));
    put(i, int(firstbithigh(int(1))));
    put(i, int(firstbitlow(int(1))));
    put(i, int(firstbithigh((-2147483647 - 1))));
    put(i, int(firstbitlow((-2147483647 - 1))));
    put(i, int(firstbithigh(int(-1))));
    put(i, int(firstbitlow(int(-1))));
    put(i, int(firstbithigh(int64_t(0ll))));
    put(i, int(firstbitlow(int64_t(0ll))));
    put(i, int(firstbithigh(int64_t(1ll))));
    put(i, int(firstbitlow(int64_t(1ll))));
    put(i, int(firstbithigh((int64_t(-9223372036854775807ll) - 1ll))));
    put(i, int(firstbitlow((int64_t(-9223372036854775807ll) - 1ll))));
    put(i, int(firstbithigh(int64_t(-1ll))));
    put(i, int(firstbitlow(int64_t(-1ll))));
    put(i, int(firstbithigh(0u)));
    put(i, int(firstbitlow(0u)));
    put(i, int(firstbithigh(1u)));
    put(i, int(firstbitlow(1u)));
    put(i, int(firstbithigh(2147483648u)));
    put(i, int(firstbitlow(2147483648u)));
    put(i, int(firstbithigh(uint64_t(0ull))));
    put(i, int(firstbitlow(uint64_t(0ull))));
    put(i, int(firstbithigh(uint64_t(1ull))));
    put(i, int(firstbitlow(uint64_t(1ull))));
    put(i, int(firstbithigh(uint64_t(9223372036854775808ull))));
    put(i, int(firstbitlow(uint64_t(9223372036854775808ull))));
    put(i, int(firstbithigh(uint64_t(4294967296ull))));
    put(i, int(firstbitlow(uint64_t(4294967296ull))));
    put(i, int(firstbithigh(uint64_t(1099511627776ull))));
    put(i, int(firstbitlow(uint64_t(1099511627776ull))));
    put(i, int(firstbithigh(uint64_t(18446744069414584320ull))));
    put(i, int(firstbitlow(uint64_t(18446744069414584320ull))));
    put(i, int(firstbithigh(int64_t(-4294967296ll))));
    put(i, int(firstbitlow(int64_t(-4294967296ll))));
    put(i, int(firstbithigh(int64_t(4294967296ll))));
    put(i, int(firstbitlow(int64_t(4294967296ll))));
    put(i, int(reversebits(1u)));
    put(i, int(reversebits(int(1))));
    put(i, int(reversebits(2147483648u)));
    put64(i, uint64_t(reversebits(uint64_t(1ull))));
    put64(i, uint64_t(reversebits(uint64_t(4294967296ull))));
    put64(i, uint64_t(reversebits(uint64_t(18446744069414584320ull))));
    put64(i, uint64_t(reversebits(int64_t(1ll))));
    put64(i, uint64_t(reversebits(uint64_t(0ull))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

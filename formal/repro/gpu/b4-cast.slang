// Part B4: narrowing and sign-changing integer casts; run-time half then literal half.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[300 300 -129 -129 128 128 -1 -1 255 255 40000 40000 -32769 -32769 -1 -1 65535 65535 -2147483648 0 -2147483648 0 2147483647 -1 2147483647 -1 5 1 5 1 -1 -1 -1 -1 -1 -2147483648 -1 -128 -1 -128 -1 -128 -1 -128 -1 -128 -1 -128 255 255 255 255 -1 -32768 -1 -32768 -1 -32768 -1 -32768 65535 -1 -1 65535 -1 -1 65535 -1 -1 -1 -1 -1 -1 128 -256], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(int8_t(int(gIn[0]))));
    put(i, int(uint8_t(int(gIn[1]))));
    put(i, int(int8_t(int(gIn[2]))));
    put(i, int(uint8_t(int(gIn[3]))));
    put(i, int(int8_t(int(gIn[4]))));
    put(i, int(uint8_t(int(gIn[5]))));
    put(i, int(int8_t(int(gIn[6]))));
    put(i, int(uint8_t(int(gIn[7]))));
    put(i, int(int8_t(int(gIn[8]))));
    put(i, int(uint8_t(int(gIn[9]))));
    put(i, int(int16_t(int(gIn[10]))));
    put(i, int(uint16_t(int(gIn[11]))));
    put(i, int(int16_t(int(gIn[12]))));
    put(i, int(uint16_t(int(gIn[13]))));
    put(i, int(int16_t(int(gIn[14]))));
    put(i, int(uint16_t(int(gIn[15]))));
    put(i, int(int16_t(int(gIn[16]))));
    put(i, int(uint16_t(int(gIn[17]))));
    put(i, int(int(int64_t((uint64_t(uint(gIn[19])) << 32) | uint64_t(uint(gIn[18]))))));
    put(i, int(uint(int64_t((uint64_t(uint(gIn[21])) << 32) | uint64_t(uint(gIn[20]))))));
    put(i, int(int(int64_t((uint64_t(uint(gIn[23])) << 32) | uint64_t(uint(gIn[22]))))));
    put(i, int(uint(int64_t((uint64_t(uint(gIn[25])) << 32) | uint64_t(uint(gIn[24]))))));
    put(i, int(int(int64_t((uint64_t(uint(gIn[27])) << 32) | uint64_t(uint(gIn[26]))))));
    put(i, int(uint(int64_t((uint64_t(uint(gIn[29])) << 32) | uint64_t(uint(gIn[28]))))));
    put(i, int(int(int64_t((uint64_t(uint(gIn[31])) << 32) | uint64_t(uint(gIn[30]))))));
    put(i, int(uint(int64_t((uint64_t(uint(gIn[33])) << 32) | uint64_t(uint(gIn[32]))))));
    put(i, int(int(uint(gIn[34]))));
    put(i, int(int(uint(gIn[35]))));
    put(i, int(uint(int8_t(gIn[36]))));
    put(i, int(uint(int8_t(gIn[37]))));
    put(i, int(uint16_t(int8_t(gIn[38]))));
    put(i, int(uint16_t(int8_t(gIn[39]))));
    put64(i, uint64_t(int64_t(int8_t(gIn[40]))));
    put64(i, uint64_t(int64_t(int8_t(gIn[41]))));
    put64(i, uint64_t(uint64_t(int8_t(gIn[42]))));
    put64(i, uint64_t(uint64_t(int8_t(gIn[43]))));
    put(i, int(int16_t(int8_t(gIn[44]))));
    put(i, int(int16_t(int8_t(gIn[45]))));
    put(i, int(uint8_t(int8_t(gIn[46]))));
    put(i, int(uint8_t(int8_t(gIn[47]))));
    put(i, int(int8_t(uint8_t(gIn[48]))));
    put(i, int(int(uint8_t(gIn[49]))));
    put64(i, uint64_t(uint64_t(uint8_t(gIn[50]))));
    put64(i, uint64_t(int64_t(uint8_t(gIn[51]))));
    put(i, int(uint(int16_t(gIn[52]))));
    put(i, int(uint(int16_t(gIn[53]))));
    put64(i, uint64_t(uint64_t(int16_t(gIn[54]))));
    put64(i, uint64_t(uint64_t(int16_t(gIn[55]))));
    put(i, int(int8_t(int16_t(gIn[56]))));
    put(i, int(int8_t(int16_t(gIn[57]))));
    put(i, int(uint8_t(int16_t(gIn[58]))));
    put(i, int(uint8_t(int16_t(gIn[59]))));
    put64(i, uint64_t(int64_t(uint16_t(gIn[60]))));
    put64(i, uint64_t(int64_t(uint(gIn[61]))));
    put64(i, uint64_t(int64_t(int(gIn[62]))));
    put64(i, uint64_t(uint64_t(uint16_t(gIn[63]))));
    put64(i, uint64_t(uint64_t(uint(gIn[64]))));
    put64(i, uint64_t(uint64_t(int(gIn[65]))));
    put(i, int(int16_t(uint16_t(gIn[66]))));
    put(i, int(int16_t(uint(gIn[67]))));
    put(i, int(int16_t(int(gIn[68]))));
    put(i, int(int(uint64_t((uint64_t(uint(gIn[70])) << 32) | uint64_t(uint(gIn[69]))))));
    put(i, int(int8_t(uint64_t((uint64_t(uint(gIn[72])) << 32) | uint64_t(uint(gIn[71]))))));
    put(i, int(int8_t(int64_t((uint64_t(uint(gIn[74])) << 32) | uint64_t(uint(gIn[73]))))));
    put(i, int(int8_t(int(300))));
    put(i, int(uint8_t(int(300))));
    put(i, int(int8_t(int(-129))));
    put(i, int(uint8_t(int(-129))));
    put(i, int(int8_t(int(128))));
    put(i, int(uint8_t(int(128))));
    put(i, int(int8_t(int(-1))));
    put(i, int(uint8_t(int(-1))));
    put(i, int(int8_t(int(255))));
    put(i, int(uint8_t(int(255))));
    put(i, int(int16_t(int(40000))));
    put(i, int(uint16_t(int(40000))));
    put(i, int(int16_t(int(-32769))));
    put(i, int(uint16_t(int(-32769))));
    put(i, int(int16_t(int(-1))));
    put(i, int(uint16_t(int(-1))));
    put(i, int(int16_t(int(65535))));
    put(i, int(uint16_t(int(65535))));
    put(i, int(int(int64_t(2147483648ll))));
    put(i, int(uint(int64_t(2147483648ll))));
    put(i, int(int(int64_t(-2147483649ll))));
    put(i, int(uint(int64_t(-2147483649ll))));
    put(i, int(int(int64_t(4294967301ll))));
    put(i, int(uint(int64_t(4294967301ll))));
    put(i, int(int(int64_t(-1ll))));
    put(i, int(uint(int64_t(-1ll))));
    put(i, int(int(4294967295u)));
    put(i, int(int(2147483648u)));
    put(i, int(uint(int8_t(-1))));
    put(i, int(uint(int8_t(-128))));
    put(i, int(uint16_t(int8_t(-1))));
    put(i, int(uint16_t(int8_t(-128))));
    put64(i, uint64_t(int64_t(int8_t(-1))));
    put64(i, uint64_t(int64_t(int8_t(-128))));
    put64(i, uint64_t(uint64_t(int8_t(-1))));
    put64(i, uint64_t(uint64_t(int8_t(-128))));
    put(i, int(int16_t(int8_t(-1))));
    put(i, int(int16_t(int8_t(-128))));
    put(i, int(uint8_t(int8_t(-1))));
    put(i, int(uint8_t(int8_t(-128))));
    put(i, int(int8_t(uint8_t(255))));
    put(i, int(int(uint8_t(255))));
    put64(i, uint64_t(uint64_t(uint8_t(255))));
    put64(i, uint64_t(int64_t(uint8_t(255))));
    put(i, int(uint(int16_t(-1))));
    put(i, int(uint(int16_t(-32768))));
    put64(i, uint64_t(uint64_t(int16_t(-1))));
    put64(i, uint64_t(uint64_t(int16_t(-32768))));
    put(i, int(int8_t(int16_t(-1))));
    put(i, int(int8_t(int16_t(-32768))));
    put(i, int(uint8_t(int16_t(-1))));
    put(i, int(uint8_t(int16_t(-32768))));
    put64(i, uint64_t(int64_t(uint16_t(65535))));
    put64(i, uint64_t(int64_t(4294967295u)));
    put64(i, uint64_t(int64_t(int(-1))));
    put64(i, uint64_t(uint64_t(uint16_t(65535))));
    put64(i, uint64_t(uint64_t(4294967295u)));
    put64(i, uint64_t(uint64_t(int(-1))));
    put(i, int(int16_t(uint16_t(65535))));
    put(i, int(int16_t(4294967295u)));
    put(i, int(int16_t(int(-1))));
    put(i, int(int(uint64_t(18446744073709551615ull))));
    put(i, int(int8_t(uint64_t(18446744073709551615ull))));
    put(i, int(int8_t(int64_t(-1099511627648ll))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

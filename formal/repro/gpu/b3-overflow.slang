// Part B3: wrap-around of + - * and unary minus, abs at 32/64 bits; run-time half then literal half.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[127 1 -128 1 127 2 16 16 3 64 -128 127 255 1 0 1 255 2 16 16 3 128 1 32767 1 -32768 1 32767 2 256 256 3 16384 -32768 32767 65535 1 0 1 65535 2 256 256 3 32768 1 2147483647 1 -2147483648 1 2147483647 2 65536 65536 3 1073741824 -2147483648 -2147483648 -5 2147483647 -1 1 0 1 -1 2 65536 65536 3 -2147483648 1 -1 -1 2147483647 1 0 0 -2147483648 1 0 -1 2147483647 2 0 0 1 0 1 3 0 0 1073741824 0 -2147483648 0 -2147483648 -5 -1 -1 2147483647 -1 -1 1 0 0 0 1 0 -1 -1 2 0 0 1 0 1 3 0 0 -2147483648 1 0 -1 -1], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(int8_t(gIn[0]) + int8_t(gIn[1])));
    put(i, int(int8_t(gIn[2]) - int8_t(gIn[3])));
    put(i, int(int8_t(gIn[4]) * int8_t(gIn[5])));
    put(i, int(int8_t(gIn[6]) * int8_t(gIn[7])));
    put(i, int(int8_t(gIn[8]) * int8_t(gIn[9])));
    put(i, int(-int8_t(gIn[10])));
    put(i, int((int8_t(gIn[11]) + int8_t(gIn[11])) / 2));
    put(i, int(uint8_t(gIn[12]) + uint8_t(gIn[13])));
    put(i, int(uint8_t(gIn[14]) - uint8_t(gIn[15])));
    put(i, int(uint8_t(gIn[16]) * uint8_t(gIn[17])));
    put(i, int(uint8_t(gIn[18]) * uint8_t(gIn[19])));
    put(i, int(uint8_t(gIn[20]) * uint8_t(gIn[21])));
    put(i, int(-uint8_t(gIn[22])));
    put(i, int(int16_t(gIn[23]) + int16_t(gIn[24])));
    put(i, int(int16_t(gIn[25]) - int16_t(gIn[26])));
    put(i, int(int16_t(gIn[27]) * int16_t(gIn[28])));
    put(i, int(int16_t(gIn[29]) * int16_t(gIn[30])));
    put(i, int(int16_t(gIn[31]) * int16_t(gIn[32])));
    put(i, int(-int16_t(gIn[33])));
    put(i, int((int16_t(gIn[34]) + int16_t(gIn[34])) / 2));
    put(i, int(uint16_t(gIn[35]) + uint16_t(gIn[36])));
    put(i, int(uint16_t(gIn[37]) - uint16_t(gIn[38])));
    put(i, int(uint16_t(gIn[39]) * uint16_t(gIn[40])));
    put(i, int(uint16_t(gIn[41]) * uint16_t(gIn[42])));
    put(i, int(uint16_t(gIn[43]) * uint16_t(gIn[44])));
    put(i, int(-uint16_t(gIn[45])));
    put(i, int(int(gIn[46]) + int(gIn[47])));
    put(i, int(int(gIn[48]) - int(gIn[49])));
    put(i, int(int(gIn[50]) * int(gIn[51])));
    put(i, int(int(gIn[52]) * int(gIn[53])));
    put(i, int(int(gIn[54]) * int(gIn[55])));
    put(i, int(-int(gIn[56])));
    put(i, int(abs(int(gIn[57]))));
    put(i, int(abs(int(gIn[58]))));
    put(i, int((int(gIn[59]) + int(gIn[59])) / 2));
    put(i, int(uint(gIn[60]) + uint(gIn[61])));
    put(i, int(uint(gIn[62]) - uint(gIn[63])));
    put(i, int(uint(gIn[64]) * uint(gIn[65])));
    put(i, int(uint(gIn[66]) * uint(gIn[67])));
    put(i, int(uint(gIn[68]) * uint(gIn[69])));
    put(i, int(-uint(gIn[70])));
    put(i, int(abs(uint(gIn[71]))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[73])) << 32) | uint64_t(uint(gIn[72]))) + int64_t((uint64_t(uint(gIn[75])) << 32) | uint64_t(uint(gIn[74])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[77])) << 32) | uint64_t(uint(gIn[76]))) - int64_t((uint64_t(uint(gIn[79])) << 32) | uint64_t(uint(gIn[78])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[81])) << 32) | uint64_t(uint(gIn[80]))) * int64_t((uint64_t(uint(gIn[83])) << 32) | uint64_t(uint(gIn[82])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[85])) << 32) | uint64_t(uint(gIn[84]))) * int64_t((uint64_t(uint(gIn[87])) << 32) | uint64_t(uint(gIn[86])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[89])) << 32) | uint64_t(uint(gIn[88]))) * int64_t((uint64_t(uint(gIn[91])) << 32) | uint64_t(uint(gIn[90])))));
    put64(i, uint64_t(-int64_t((uint64_t(uint(gIn[93])) << 32) | uint64_t(uint(gIn[92])))));
    put64(i, uint64_t(abs(int64_t((uint64_t(uint(gIn[95])) << 32) | uint64_t(uint(gIn[94]))))));
    put64(i, uint64_t(abs(int64_t((uint64_t(uint(gIn[97])) << 32) | uint64_t(uint(gIn[96]))))));
    put64(i, uint64_t((int64_t((uint64_t(uint(gIn[99])) << 32) | uint64_t(uint(gIn[98]))) + int64_t((uint64_t(uint(gIn[99])) << 32) | uint64_t(uint(gIn[98])))) / 2));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[101])) << 32) | uint64_t(uint(gIn[100]))) + uint64_t((uint64_t(uint(gIn[103])) << 32) | uint64_t(uint(gIn[102])))));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[105])) << 32) | uint64_t(uint(gIn[104]))) - uint64_t((uint64_t(uint(gIn[107])) << 32) | uint64_t(uint(gIn[106])))));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[109])) << 32) | uint64_t(uint(gIn[108]))) * uint64_t((uint64_t(uint(gIn[111])) << 32) | uint64_t(uint(gIn[110])))));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[113])) << 32) | uint64_t(uint(gIn[112]))) * uint64_t((uint64_t(uint(gIn[115])) << 32) | uint64_t(uint(gIn[114])))));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[117])) << 32) | uint64_t(uint(gIn[116]))) * uint64_t((uint64_t(uint(gIn[119])) << 32) | uint64_t(uint(gIn[118])))));
    put64(i, uint64_t(-uint64_t((uint64_t(uint(gIn[121])) << 32) | uint64_t(uint(gIn[120])))));
    put64(i, uint64_t(abs(uint64_t((uint64_t(uint(gIn[123])) << 32) | uint64_t(uint(gIn[122]))))));
    put(i, int(int8_t(127) + int8_t(1)));
    put(i, int(int8_t(-128) - int8_t(1)));
    put(i, int(int8_t(127) * int8_t(2)));
    put(i, int(int8_t(16) * int8_t(16)));
    put(i, int(int8_t(3) * int8_t(64)));
    put(i, int(-int8_t(-128)));
    put(i, int((int8_t(127) + int8_t(127)) / 2));
    put(i, int(uint8_t(255) + uint8_t(1)));
    put(i, int(uint8_t(0) - uint8_t(1)));
    put(i, int(uint8_t(255) * uint8_t(2)));
    put(i, int(uint8_t(16) * uint8_t(16)));
    put(i, int(uint8_t(3) * uint8_t(128)));
    put(i, int(-uint8_t(1)));
    put(i, int(int16_t(32767) + int16_t(1)));
    put(i, int(int16_t(-32768) - int16_t(1)));
    put(i, int(int16_t(32767) * int16_t(2)));
    put(i, int(int16_t(256) * int16_t(256)));
    put(i, int(int16_t(3) * int16_t(16384)));
    put(i, int(-int16_t(-32768)));
    put(i, int((int16_t(32767) + int16_t(32767)) / 2));
    put(i, int(uint16_t(65535) + uint16_t(1)));
    put(i, int(uint16_t(0) - uint16_t(1)));
    put(i, int(uint16_t(65535) * uint16_t(2)));
    put(i, int(uint16_t(256) * uint16_t(256)));
    put(i, int(uint16_t(3) * uint16_t(32768)));
    put(i, int(-uint16_t(1)));
    put(i, int(int(2147483647) + int(1)));
    put(i, int((-2147483647 - 1) - int(1)));
    put(i, int(int(2147483647) * int(2)));
    put(i, int(int(65536) * int(65536)));
    put(i, int(int(3) * int(1073741824)));
    put(i, int(-(-2147483647 - 1)));
    put(i, int(abs((-2147483647 - 1))));
    put(i, int(abs(int(-5))));
    put(i, int((int(2147483647) + int(2147483647)) / 2));
    put(i, int(4294967295u + 1u));
    put(i, int(0u - 1u));
    put(i, int(4294967295u * 2u));
    put(i, int(65536u * 65536u));
    put(i, int(3u * 2147483648u));
    put(i, int(-1u));
    put(i, int(abs(4294967295u)));
    put64(i, uint64_t(int64_t(9223372036854775807ll) + int64_t(1ll)));
    put64(i, uint64_t((int64_t(-9223372036854775807ll) - 1ll) - int64_t(1ll)));
    put64(i, uint64_t(int64_t(9223372036854775807ll) * int64_t(2ll)));
    put64(i, uint64_t(int64_t(4294967296ll) * int64_t(4294967296ll)));
    put64(i, uint64_t(int64_t(3ll) * int64_t(4611686018427387904ll)));
    put64(i, uint64_t(-(int64_t(-9223372036854775807ll) - 1ll)));
    put64(i, uint64_t(abs((int64_t(-9223372036854775807ll) - 1ll))));
    put64(i, uint64_t(abs(int64_t(-5ll))));
    put64(i, uint64_t((int64_t(9223372036854775807ll) + int64_t(9223372036854775807ll)) / 2));
    put64(i, uint64_t(uint64_t(18446744073709551615ull) + uint64_t(1ull)));
    put64(i, uint64_t(uint64_t(0ull) - uint64_t(1ull)));
    put64(i, uint64_t(uint64_t(18446744073709551615ull) * uint64_t(2ull)));
    put64(i, uint64_t(uint64_t(4294967296ull) * uint64_t(4294967296ull)));
    put64(i, uint64_t(uint64_t(3ull) * uint64_t(9223372036854775808ull)));
    put64(i, uint64_t(-uint64_t(1ull)));
    put64(i, uint64_t(abs(uint64_t(18446744073709551615ull))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

// Part B5: float<->int conversions incl. out-of-range, NaN, inf, rounding; run-time half then literal half.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[1075838976 -1071644672 1325400063 -822083584 1325400064 1328730206 -818753442 2139095040 -8388608 2143289344 1075838976 -1090519040 -1082298204 -1082130432 1333788671 1333788672 1335165689 2139095040 -8388608 2143289344 1124060365 -1023377408 1124073472 1128792064 -1023344640 2143289344 1132429312 1132462080 -1082130432 1133903872 -1090519040 -956301082 1193033728 -954449920 1199570816 1200142336 -1082130432 1593793007 1594541859 -552941789 2139095040 2143289344 -1071644672 1601817817 1602930467 -1082130432 2139095040 2143289344 -1090519040 16777217 16777219 2147483647 -16777219 -2147483647 -1 16777219 -2147483647 1 2097152 -1 2147483647 0 -2147483648 -1 -1 -128 65535 -32768], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(int(asfloat(gIn[0]))));
    put(i, int(int(asfloat(gIn[1]))));
    put(i, int(int(asfloat(gIn[2]))));
    put(i, int(int(asfloat(gIn[3]))));
    put(i, int(int(asfloat(gIn[4]))));
    put(i, int(int(asfloat(gIn[5]))));
    put(i, int(int(asfloat(gIn[6]))));
    put(i, int(int(asfloat(gIn[7]))));
    put(i, int(int(asfloat(gIn[8]))));
    put(i, int(int(asfloat(gIn[9]))));
    put(i, int(uint(asfloat(gIn[10]))));
    put(i, int(uint(asfloat(gIn[11]))));
    put(i, int(uint(asfloat(gIn[12]))));
    put(i, int(uint(asfloat(gIn[13]))));
    put(i, int(uint(asfloat(gIn[14]))));
    put(i, int(uint(asfloat(gIn[15]))));
    put(i, int(uint(asfloat(gIn[16]))));
    put(i, int(uint(asfloat(gIn[17]))));
    put(i, int(uint(asfloat(gIn[18]))));
    put(i, int(uint(asfloat(gIn[19]))));
    put(i, int(int8_t(asfloat(gIn[20]))));
    put(i, int(int8_t(asfloat(gIn[21]))));
    put(i, int(int8_t(asfloat(gIn[22]))));
    put(i, int(int8_t(asfloat(gIn[23]))));
    put(i, int(int8_t(asfloat(gIn[24]))));
    put(i, int(int8_t(asfloat(gIn[25]))));
    put(i, int(uint8_t(asfloat(gIn[26]))));
    put(i, int(uint8_t(asfloat(gIn[27]))));
    put(i, int(uint8_t(asfloat(gIn[28]))));
    put(i, int(uint8_t(asfloat(gIn[29]))));
    put(i, int(uint8_t(asfloat(gIn[30]))));
    put(i, int(int16_t(asfloat(gIn[31]))));
    put(i, int(int16_t(asfloat(gIn[32]))));
    put(i, int(int16_t(asfloat(gIn[33]))));
    put(i, int(uint16_t(asfloat(gIn[34]))));
    put(i, int(uint16_t(asfloat(gIn[35]))));
    put(i, int(uint16_t(asfloat(gIn[36]))));
    put64(i, uint64_t(int64_t(asfloat(gIn[37]))));
    put64(i, uint64_t(int64_t(asfloat(gIn[38]))));
    put64(i, uint64_t(int64_t(asfloat(gIn[39]))));
    put64(i, uint64_t(int64_t(asfloat(gIn[40]))));
    put64(i, uint64_t(int64_t(asfloat(gIn[41]))));
    put64(i, uint64_t(int64_t(asfloat(gIn[42]))));
    put64(i, uint64_t(uint64_t(asfloat(gIn[43]))));
    put64(i, uint64_t(uint64_t(asfloat(gIn[44]))));
    put64(i, uint64_t(uint64_t(asfloat(gIn[45]))));
    put64(i, uint64_t(uint64_t(asfloat(gIn[46]))));
    put64(i, uint64_t(uint64_t(asfloat(gIn[47]))));
    put64(i, uint64_t(uint64_t(asfloat(gIn[48]))));
    put(i, int(asint(float(int(gIn[49])))));
    put(i, int(asint(float(int(gIn[50])))));
    put(i, int(asint(float(int(gIn[51])))));
    put(i, int(asint(float(int(gIn[52])))));
    put(i, int(asint(float(int(gIn[53])))));
    put(i, int(asint(float(uint(gIn[54])))));
    put(i, int(asint(float(uint(gIn[55])))));
    put(i, int(asint(float(uint(gIn[56])))));
    put(i, int(asint(float(int64_t((uint64_t(uint(gIn[58])) << 32) | uint64_t(uint(gIn[57])))))));
    put(i, int(asint(float(int64_t((uint64_t(uint(gIn[60])) << 32) | uint64_t(uint(gIn[59])))))));
    put(i, int(asint(float(int64_t((uint64_t(uint(gIn[62])) << 32) | uint64_t(uint(gIn[61])))))));
    put(i, int(asint(float(uint64_t((uint64_t(uint(gIn[64])) << 32) | uint64_t(uint(gIn[63])))))));
    put(i, int(asint(float(int8_t(gIn[65])))));
    put(i, int(asint(float(uint16_t(gIn[66])))));
    put(i, int(asint(float(int16_t(gIn[67])))));
    put(i, int(int(2.5f)));
    put(i, int(int(-2.5f)));
    put(i, int(int(2147483520.0f)));
    put(i, int(int(-2147483648.0f)));
    put(i, int(int(2147483648.0f)));
    put(i, int(int(3000000000.0f)));
    put(i, int(int(-3000000000.0f)));
    put(i, int(int((1.0f / 0.0f))));
    put(i, int(int((-1.0f / 0.0f))));
    put(i, int(int((0.0f / 0.0f))));
    put(i, int(uint(2.5f)));
    put(i, int(uint(-0.5f)));
    put(i, int(uint(-0.99f)));
    put(i, int(uint(-1.0f)));
    put(i, int(uint(4294967040.0f)));
    put(i, int(uint(4294967296.0f)));
    put(i, int(uint(5000000000.0f)));
    put(i, int(uint((1.0f / 0.0f))));
    put(i, int(uint((-1.0f / 0.0f))));
    put(i, int(uint((0.0f / 0.0f))));
    put(i, int(int8_t(127.9f)));
    put(i, int(int8_t(-128.5f)));
    put(i, int(int8_t(128.0f)));
    put(i, int(int8_t(200.0f)));
    put(i, int(int8_t(-129.0f)));
    put(i, int(int8_t((0.0f / 0.0f))));
    put(i, int(uint8_t(255.5f)));
    put(i, int(uint8_t(256.0f)));
    put(i, int(uint8_t(-1.0f)));
    put(i, int(uint8_t(300.0f)));
    put(i, int(uint8_t(-0.5f)));
    put(i, int(int16_t(-32768.9f)));
    put(i, int(int16_t(40000.0f)));
    put(i, int(int16_t(-40000.0f)));
    put(i, int(uint16_t(65535.5f)));
    put(i, int(uint16_t(70000.0f)));
    put(i, int(uint16_t(-1.0f)));
    put64(i, uint64_t(int64_t(9.2e+18f)));
    put64(i, uint64_t(int64_t(1e+19f)));
    put64(i, uint64_t(int64_t(-1e+19f)));
    put64(i, uint64_t(int64_t((1.0f / 0.0f))));
    put64(i, uint64_t(int64_t((0.0f / 0.0f))));
    put64(i, uint64_t(int64_t(-2.5f)));
    put64(i, uint64_t(uint64_t(1.8e+19f)));
    put64(i, uint64_t(uint64_t(2e+19f)));
    put64(i, uint64_t(uint64_t(-1.0f)));
    put64(i, uint64_t(uint64_t((1.0f / 0.0f))));
    put64(i, uint64_t(uint64_t((0.0f / 0.0f))));
    put64(i, uint64_t(uint64_t(-0.5f)));
    put(i, int(asint(float(int(16777217)))));
    put(i, int(asint(float(int(16777219)))));
    put(i, int(asint(float(int(2147483647)))));
    put(i, int(asint(float(int(-16777219)))));
    put(i, int(asint(float(int(-2147483647)))));
    put(i, int(asint(float(4294967295u))));
    put(i, int(asint(float(16777219u))));
    put(i, int(asint(float(2147483649u))));
    put(i, int(asint(float(int64_t(9007199254740993ll)))));
    put(i, int(asint(float(int64_t(9223372036854775807ll)))));
    put(i, int(asint(float((int64_t(-9223372036854775807ll) - 1ll)))));
    put(i, int(asint(float(uint64_t(18446744073709551615ull)))));
    put(i, int(asint(float(int8_t(-128)))));
    put(i, int(asint(float(uint16_t(65535)))));
    put(i, int(asint(float(int16_t(-32768)))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

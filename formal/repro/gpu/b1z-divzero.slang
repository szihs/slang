// Part B1z: / and % by a run-time zero (undefined behaviour in the spec).
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[7 0 7 0 -7 0 -7 0 0 0 0 0 7 0 7 0 -7 0 -7 0 0 0 0 0 7 0 7 0 -7 0 -7 0 0 0 0 0 7 0 0 0 7 0 0 0 -7 -1 0 0 -7 -1 0 0 0 0 0 0 0 0 0 0 7 0 7 0 0 0 0 0 7 0 7 0 0 0 0 0 7 0 7 0 0 0 0 0 7 0 0 0 7 0 0 0 0 0 0 0 0 0 0 0], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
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
    put(i, int(int16_t(gIn[12]) / int16_t(gIn[13])));
    put(i, int(int16_t(gIn[14]) % int16_t(gIn[15])));
    put(i, int(int16_t(gIn[16]) / int16_t(gIn[17])));
    put(i, int(int16_t(gIn[18]) % int16_t(gIn[19])));
    put(i, int(int16_t(gIn[20]) / int16_t(gIn[21])));
    put(i, int(int16_t(gIn[22]) % int16_t(gIn[23])));
    put(i, int(int(gIn[24]) / int(gIn[25])));
    put(i, int(int(gIn[26]) % int(gIn[27])));
    put(i, int(int(gIn[28]) / int(gIn[29])));
    put(i, int(int(gIn[30]) % int(gIn[31])));
    put(i, int(int(gIn[32]) / int(gIn[33])));
    put(i, int(int(gIn[34]) % int(gIn[35])));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[37])) << 32) | uint64_t(uint(gIn[36]))) / int64_t((uint64_t(uint(gIn[39])) << 32) | uint64_t(uint(gIn[38])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[41])) << 32) | uint64_t(uint(gIn[40]))) % int64_t((uint64_t(uint(gIn[43])) << 32) | uint64_t(uint(gIn[42])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[45])) << 32) | uint64_t(uint(gIn[44]))) / int64_t((uint64_t(uint(gIn[47])) << 32) | uint64_t(uint(gIn[46])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[49])) << 32) | uint64_t(uint(gIn[48]))) % int64_t((uint64_t(uint(gIn[51])) << 32) | uint64_t(uint(gIn[50])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[53])) << 32) | uint64_t(uint(gIn[52]))) / int64_t((uint64_t(uint(gIn[55])) << 32) | uint64_t(uint(gIn[54])))));
    put64(i, uint64_t(int64_t((uint64_t(uint(gIn[57])) << 32) | uint64_t(uint(gIn[56]))) % int64_t((uint64_t(uint(gIn[59])) << 32) | uint64_t(uint(gIn[58])))));
    put(i, int(uint8_t(gIn[60]) / uint8_t(gIn[61])));
    put(i, int(uint8_t(gIn[62]) % uint8_t(gIn[63])));
    put(i, int(uint8_t(gIn[64]) / uint8_t(gIn[65])));
    put(i, int(uint8_t(gIn[66]) % uint8_t(gIn[67])));
    put(i, int(uint16_t(gIn[68]) / uint16_t(gIn[69])));
    put(i, int(uint16_t(gIn[70]) % uint16_t(gIn[71])));
    put(i, int(uint16_t(gIn[72]) / uint16_t(gIn[73])));
    put(i, int(uint16_t(gIn[74]) % uint16_t(gIn[75])));
    put(i, int(uint(gIn[76]) / uint(gIn[77])));
    put(i, int(uint(gIn[78]) % uint(gIn[79])));
    put(i, int(uint(gIn[80]) / uint(gIn[81])));
    put(i, int(uint(gIn[82]) % uint(gIn[83])));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[85])) << 32) | uint64_t(uint(gIn[84]))) / uint64_t((uint64_t(uint(gIn[87])) << 32) | uint64_t(uint(gIn[86])))));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[89])) << 32) | uint64_t(uint(gIn[88]))) % uint64_t((uint64_t(uint(gIn[91])) << 32) | uint64_t(uint(gIn[90])))));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[93])) << 32) | uint64_t(uint(gIn[92]))) / uint64_t((uint64_t(uint(gIn[95])) << 32) | uint64_t(uint(gIn[94])))));
    put64(i, uint64_t(uint64_t((uint64_t(uint(gIn[97])) << 32) | uint64_t(uint(gIn[96]))) % uint64_t((uint64_t(uint(gIn[99])) << 32) | uint64_t(uint(gIn[98])))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

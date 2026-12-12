// Part B7c: abs() on 8/16-bit integers.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[-128 -5 255 -32768 -5 65535 -128 -32768 -5 -300], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(abs(int8_t(gIn[0]))));
    put(i, int(abs(int8_t(gIn[1]))));
    put(i, int(abs(uint8_t(gIn[2]))));
    put(i, int(abs(int16_t(gIn[3]))));
    put(i, int(abs(int16_t(gIn[4]))));
    put(i, int(abs(uint16_t(gIn[5]))));
    put(i, int(int(abs(int8_t(gIn[6])))));
    put(i, int(int(abs(int16_t(gIn[7])))));
    put(i, int(int(abs(int8_t(gIn[8])))));
    put(i, int(int(abs(int16_t(gIn[9])))));
    put(i, int(abs(int8_t(-128))));
    put(i, int(abs(int8_t(-5))));
    put(i, int(abs(uint8_t(255))));
    put(i, int(abs(int16_t(-32768))));
    put(i, int(abs(int16_t(-5))));
    put(i, int(abs(uint16_t(65535))));
    put(i, int(int(abs(int8_t(-128)))));
    put(i, int(int(abs(int16_t(-32768)))));
    put(i, int(int(abs(int8_t(-5)))));
    put(i, int(int(abs(int16_t(-300)))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

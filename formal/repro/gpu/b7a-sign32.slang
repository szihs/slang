// Part B7a: sign() on int.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=cuda, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -skip-spirv-validation
//TEST_INPUT:ubuffer(data=[-5 0 -2147483648 7], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;
void put(inout int i, int v) { gOut[i] = v; i++; }
void put64(inout int i, uint64_t v) { gOut[i] = int(uint(v)); gOut[i + 1] = int(uint(v >> 32)); i += 2; }
[numthreads(1, 1, 1)]
void computeMain()
{
    int i = 0;
    put(i, int(int(sign(int(gIn[0])))));
    put(i, int(int(sign(int(gIn[1])))));
    put(i, int(int(sign(int(gIn[2])))));
    put(i, int(int(sign(int(gIn[3])))));
    put(i, int(int(sign(int(-5)))));
    put(i, int(int(sign(int(0)))));
    put(i, int(int(sign((-2147483647 - 1)))));
    put(i, int(int(sign(int(7)))));
}
// CHECK: type: int32_t
// CHECK: FORCE-DUMP-SENTINEL

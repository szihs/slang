//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
// `c ? m : i` with a matrix<int16_t,2,2> and an int cuts the int to 16 bits at run time.
// Run (the file must be under tests/): slang-test tests/<folder>/F51-select-matrix-scalar-runtime.slang
// Expected output buffer: 70000 70000 70001. Observed on the Mac debug build at dc29aa6389: 4464 70000 70001.
//TEST_INPUT:ubuffer(data=[70000 0], stride=4):name=gIn
RWStructuredBuffer<int> gIn;
//TEST_INPUT:ubuffer(data=[0 0 0], stride=4):out,name=gOut
RWStructuredBuffer<int> gOut;

[numthreads(1, 1, 1)]
void computeMain()
{
    int i = gIn[0];                 // 70000
    bool c = gIn[1] != 0;           // false
    matrix<int16_t,2,2> m = matrix<int16_t,2,2>(1, 2, 3, 4);
    vector<int16_t,3> v = vector<int16_t,3>(1, 2, 3);
    let rm = c ? m : i;             // matrix and scalar
    let rv = c ? v : i;             // vector and scalar (control)
    let ra = m + i;                 // matrix arithmetic (control)
    gOut[0] = int(rm[0][0]);
    gOut[1] = int(rv[0]);
    gOut[2] = int(ra[0][0]);
}
// CHECK: type: int32_t
// CHECK-NEXT: 70000
// CHECK-NEXT: 70000
// CHECK-NEXT: 70001

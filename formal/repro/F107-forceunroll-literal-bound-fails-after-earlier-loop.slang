// `[ForceUnroll] for (uint i14 = 0u; i14 < 3u; i14++)` is rejected with E40020 when a particular
// loop comes before it in the same function.
// Run:      slangc F107-forceunroll-literal-bound-fails-after-earlier-loop.slang -target hlsl -entry computeMain -stage compute -o x.hlsl
// Observed: error[E40020] "loop unrolling failed ... loop does not terminate within the limited
//           number of iterations, unrolling is aborted" at the [ForceUnroll] line, on every
//           target, on the Linux release build and on the July build. The earlier loop is a
//           do-while whose switch has a labelled break and a continue. This is the shrinker's
//           output; hand-cut versions without the inout struct compile.
// Expected: the loop unrolls: its bound is the literal 3 (statements-loop.md:87-89 says an error
//           is given when the loop cannot be unrolled).
// Mac debug build at 986e2f3d82.
//TEST:COMPARE_COMPUTE(targets=cpu, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=llvm, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST_INPUT:ubuffer(data=[209 2118450202 533618929 1], stride=4):name=inBuf
RWStructuredBuffer<uint> inBuf;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=outBuf
RWStructuredBuffer<uint> outBuf;
struct State { uint h; uint o[4]; uint cnt; };
uint mixh(uint h, uint v) { return (h ^ v) * 16777619u; }
uint f0(uint x, uint y, inout State st)
{
    uint u0 = x;
    uint u1 = y;
    return 5u;
}
uint f2(uint x, uint y, inout State st)
{
    uint u0 = x;
    uint u1 = y;
    return ((u0 + u1) & (u0 | u1));
}
void run(uint a0, uint a1, uint a2, uint a3, inout State st)
{
    uint v0 = a0;
    uint v1 = a1;
    uint v2 = a2;
    uint v3 = a3;
    uint arr[4] = { a0, a1, a2, a3 };
    uint d2 = 0u;
    L3: do
    {
        d2++;
        switch ((((((a2 << (a0 & 31u)) & 1u) >= a3) ? a0 : v1) % (6u | 1u)))
        {
        case 4u:
            if ((((((1u & 15u) != 1u) ? f0(2u, 5u, st) : f2(arr[(v0) & 3u], 5u, st)) & 7u) >= 3u))
            {
                break L3;
            }
        case 2u:
            continue;
        }
    } while (d2 < 1u);
    [ForceUnroll] for (uint i14 = 0u; i14 < 3u; i14++)
    {
        st.h = mixh(st.h, 1u);
    }
}
void doOne(uint a0, uint a1, uint a2, uint a3, out uint res[7])
{
    State st; st.h = 2166136261u; st.cnt = 0u;
    st.o[0] = 0u; st.o[1] = 0u; st.o[2] = 0u; st.o[3] = 0u;
    run(a0, a1, a2, a3, st);
    res[0] = st.h; res[1] = st.o[0]; res[2] = st.o[1]; res[3] = st.o[2]; res[4] = st.o[3];
    res[5] = st.cnt; res[6] = 0u;
}

[numthreads(1,1,1)]
void computeMain()
{
    uint res[7];
    for (uint t = 0u; t < 4u; t++)
    {
        doOne(inBuf[t * 4u], inBuf[t * 4u + 1u], inBuf[t * 4u + 2u], inBuf[t * 4u + 3u], res);
        for (uint j = 0u; j < 7u; j++) outBuf[t * 7u + j] = res[j];
    }
}
// CHECK: type: uint32_t
// CHECK-NEXT: {{^}}818724162{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}
// CHECK-NEXT: {{^}}0{{$}}

// Observation, not a finding: MoltenVK fails to translate a bool4x4 struct field when debug info is on.
// Run:      slang-test tests/<dir>/obs-moltenvk-bool-matrix-field-debuginfo.slang   (file must sit under tests/)
// Observed: Mac (MoltenVK): the first line fails ("member reference base type 'bool' is not a structure
//           or union" in the translated MSL); with -g0 it passes. Linux (NVIDIA Vulkan): both pass.
//           The SPIR-V validates, so this is in the SPIR-V to MSL translation.
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type
//TEST:COMPARE_COMPUTE(targets=vk, filecheck-buffer=CHECK):-output-using-type -xslang -g0
//TEST_INPUT:ubuffer(data=[1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1], stride=4):name=inB
RWStructuredBuffer<int> inB;
//TEST_INPUT:ubuffer(data=[0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0], stride=4):out,name=outB
RWStructuredBuffer<int> outB;
int inp(int k) { return inB[k]; }
void put(int k, int v) { outB[k] = v; }
T idf<T>(T x) { return x; }
int pf(float x) { int i = int(x); return float(i) == x ? i : 2147483647; }
struct St { bool4x4 x0; };
[numthreads(1,1,1)]
void computeMain()
{
    St st;
    st.x0 = bool4x4((inp(0) != 0), (inp(1) != 0), (inp(2) != 0), (inp(3) != 0), (inp(4) != 0), (inp(5) != 0), (inp(6) != 0), (inp(7) != 0), (inp(8) != 0), (inp(9) != 0), (inp(10) != 0), (inp(11) != 0), (inp(12) != 0), (inp(13) != 0), (inp(14) != 0), (inp(15) != 0));
    {
        bool4x4 t_ = st.x0;
        put(0, (t_[0][0] ? 1 : 0));
        put(1, (t_[0][1] ? 1 : 0));
        put(2, (t_[0][2] ? 1 : 0));
        put(3, (t_[0][3] ? 1 : 0));
        put(4, (t_[1][0] ? 1 : 0));
        put(5, (t_[1][1] ? 1 : 0));
        put(6, (t_[1][2] ? 1 : 0));
        put(7, (t_[1][3] ? 1 : 0));
        put(8, (t_[2][0] ? 1 : 0));
        put(9, (t_[2][1] ? 1 : 0));
        put(10, (t_[2][2] ? 1 : 0));
        put(11, (t_[2][3] ? 1 : 0));
        put(12, (t_[3][0] ? 1 : 0));
        put(13, (t_[3][1] ? 1 : 0));
        put(14, (t_[3][2] ? 1 : 0));
        put(15, (t_[3][3] ? 1 : 0));
    }
}
// CHECK: type: int32_t
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}
// CHECK-NEXT: {{^}}1{{$}}

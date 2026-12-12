// F4: reflection layout of half3/half4 structs on CUDA (compiled with slangc -reflection-json, not run).
struct S { half4 a; float b; }
struct T { half3 a; half b; }
RWStructuredBuffer<S> gS;
RWStructuredBuffer<T> gT;
RWStructuredBuffer<half3> gH3;
RWStructuredBuffer<half4> gH4;
[numthreads(1, 1, 1)]
void computeMain() { gS[0].b = 1.0f; gT[0].b = half(1.0); gH3[0] = half3(1.0); gH4[0] = half4(1.0); }

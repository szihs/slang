// The Slang specification gives two rules for the natural layout of a struct. They differ for T1.
// Run:      slangc F01-natural-layout-small.slang -target spirv-asm -o x.spvasm -reflection-json x.json
//           slangc F01-natural-layout-small.slang -target cpp -o x.cpp -reflection-json xc.json
// Observed: b at offset 9 on both targets (the prose rule). The numbered algorithm of types-struct.md gives 16.
// Upstream master dc29aa6389.
struct T1 { double d; uint8_t a; uint8_t b; }
RWStructuredBuffer<T1> gSb;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { gSb[0].b = gSb[0].a; }

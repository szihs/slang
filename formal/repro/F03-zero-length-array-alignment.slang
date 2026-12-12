// A zero-length array: the Slang specification gives it the alignment of its element, the compiler gives 1.
// Run:      slangc F03-zero-length-array-alignment.slang -target spirv-asm -o x.spvasm -reflection-json x.json
//           slangc F03-zero-length-array-alignment.slang -target cpp -o x.cpp -reflection-json xc.json
// Observed: y at offset 1, S size 2, w at offset 2 on both targets. By types-array.md and types-struct.md,
//           z and y are at offset 4 (natural layout: S size 5, C-style layout: S size 8).
// Upstream master dc29aa6389.
struct S { uint8_t x; float z[0]; uint8_t y; }
struct Outer { S s; uint8_t w; }
RWStructuredBuffer<Outer> gSb;
[shader("compute")][numthreads(1,1,1)]
void computeMain() { gSb[0].w = gSb[0].s.y + gSb[0].s.x; }

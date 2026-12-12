// 64-bit firstbithigh/firstbitlow through a host GCC or Clang use 32-bit builtins. Also shows F13 on CPU.
// Run:      slangc F09-firstbit64-host-compiler.slang -target exe -o b2 && DYLD_LIBRARY_PATH=build/Debug/lib ./b2
// Observed: firstbithigh(1ull) = 32 (documented 0). Low 32 bits zero is undefined: 1ull<<63 gives 31 (Mac), -57 (GCC 13), 68 (Clang 14).
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

static const uint64_t X[5] = { 1ull, 2ull, 0x10000000000ull, 0x8000000000000000ull, 0x100000001ull };
static const uint OFF[3] = { 0, 0, 4 };
static const uint BITS[3] = { 32, 8, 28 };
export __extern_cpp int main()
{
    for (int i = 0; i < 5; i++)
    {
        uint64_t v = X[i];
        uint lo = uint(v);
        printf("x=%016llx  firstbithigh64 %d  firstbitlow64 %d   | firstbithigh32(lo) %d firstbitlow32(lo) %d\n",
            v, int(firstbithigh(v)), int(firstbitlow(v)), int(firstbithigh(lo)), int(firstbitlow(lo)));
    }
    uint x = 0xdeadbeefu;
    uint ins = 0x12345678u;
    for (int i = 0; i < 3; i++)
    {
        printf("off %u bits %u: extract %08x  insert(base=0) %08x\n", OFF[i], BITS[i],
            bitfieldExtract(x, OFF[i], BITS[i]), bitfieldInsert(0u, ins, OFF[i], BITS[i]));
    }
    return 0;
}

// bitfieldExtract and bitfieldInsert with offset 0 and 32 bits, on the CPU target.
// Run:      slangc F13-bitfield-full-width-exe.slang -target exe -o f13 && ./f13
// Expected: each extract deadbeef, each insert 12345678. Observed on dc29aa6389 with Apple clang: extract f17c4100, insert f17c4058 (C++ undefined behaviour).

static const uint X[4] = { 0xdeadbeefu, 0x0badf00du, 0x12345678u, 32u };
export __extern_cpp int main()
{
    for (int i = 0; i < 1; i++)
    {
        uint x = X[i];
        uint b = X[i + 1];
        uint ins = X[i + 2];
        uint n = X[i + 3];   // 32, not known at compile time
        printf("constant 32: extract %08x  insert %08x\n", bitfieldExtract(x, 0, 32), bitfieldInsert(b, ins, 0, 32));
        printf("run time 32: extract %08x  insert %08x\n", bitfieldExtract(x, 0, n), bitfieldInsert(b, ins, 0, n));
        printf("31 bits:     extract %08x  insert %08x\n", bitfieldExtract(x, 0, 31), bitfieldInsert(b, ins, 0, 31));
    }
    return 0;
}

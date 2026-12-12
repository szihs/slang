// countbits on negative int8_t counts sign-extension bits.
// Run:      slangc F08-countbits-int8-cpu.slang -target exe -o cb && DYLD_LIBRARY_PATH=build/Debug/lib ./cb
// Observed: int8_t(-1) gives 32 (documented 8); int8_t(-128) gives 25 (documented 1).
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

static const int64_t X[4] = { -1, -128, 127, 1 };
export __extern_cpp int main()
{
    for (int i = 0; i < 4; i++)
    {
        int8_t a = int8_t(X[i]);
        uint8_t ua = uint8_t(X[i]);
        int16_t b = int16_t(X[i]);
        uint16_t ub = uint16_t(X[i]);
        int c = int(X[i]);
        int64_t d = X[i];
        printf("x=%lld  countbits: int8 %u  uint8 %u  int16 %u  uint16 %u  int32 %u  int64 %u\n",
            X[i], countbits(a), countbits(ua), countbits(b), countbits(ub), countbits(c), countbits(d));
    }
    return 0;
}

// 8/16-bit firstbithigh, firstbitlow, reversebits do not compile on the CPU target.
// Run:      slangc F10-firstbit8-cpu-missing.slang -target exe -o b3
// Observed: Downstream error: I8_firstbithigh undeclared. Same on CUDA for I16_firstbitlow, U8_firstbitlow.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

static const int X[1] = { 5 };
export __extern_cpp int main()
{
    int8_t a = int8_t(X[0]);
    printf("%u\n", firstbithigh(a));
    return 0;
}

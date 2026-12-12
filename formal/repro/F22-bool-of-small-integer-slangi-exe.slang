// The same program as F22-bool-of-small-integer-slangi.slang, with `export __extern_cpp int main()` so that it also builds
// as a native executable: slangc F22-bool-of-small-integer-slangi-exe.slang -target exe -o p.exe, then run p.exe.
// slangi gives the same output for this file as for F22-bool-of-small-integer-slangi.slang (dc29aa6389).
// slangi's conversion to bool is a plain cast, not a comparison with zero (finding 22), and that
// also shows for 8- and 16-bit sources: the bool holds the integer's value.
// Run:      slangi F22-bool-of-small-integer-slangi.slang
// Observed: -6 8 / 2 / 0 / 1        (986e2f3d82)
// Expected: 1 1 / 2 / 1 / 11        (a native executable built with -target exe prints this)
// Source: slang-emit-vm.cpp:537-541 encodes Bool as Int32; castHandler at
// slang-vm-inst-impl.cpp:963-972 is a static_cast.
[noinline] int8_t opq_i8(int8_t x) { int8_t r = x; for (int i = 0; i < 1; i++) r = r; return r; }
[noinline] uint16_t opq_u16(uint16_t x) { uint16_t r = x; for (int i = 0; i < 1; i++) r = r; return r; }
export __extern_cpp int main()
{
    bool b1 = bool(opq_i8(int8_t(-6)));
    bool b2 = bool(opq_u16(uint16_t(8)));
    printf("%d %d\n", int(b1), int(b2));
    printf("%d\n", int(b1) + int(b2));
    printf("%d\n", int(b1 == true));
    int n = 0;
    if (b1) n += 1;
    if (b2 == true) n += 10;
    printf("%d\n", n);
    return 0;
}

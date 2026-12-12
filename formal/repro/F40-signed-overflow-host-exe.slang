// Host executable version of F39 and F40 for the C++ target.
// Run:      slangc F40-signed-overflow-host-exe.slang -target exe -default-downstream-compiler cpp gcc -o w1 && ./w1
//           (same with clang; add LD_LIBRARY_PATH=<build>/lib for libslang-rt)
// Observed: GCC 13.3 and Clang 14, with and without -O2:
//           a+1<a: 0   (a+a)/2: 2147483647   1-255==2 in uint8: 0   uint8(255<<1)>>1: 255
// Mac: debug build at 986e2f3d82 (Apple M4 Pro; Metal through tools/mtlrun.m because slang-test
// cannot run Metal without Xcode). Linux: release build at ea72807df1 (GTX 1650, driver 575.64.03,
// CUDA 12.9, GCC 13.3, Clang 14). Not a regression test yet.

// Host executable: signed overflow and 8-bit wrap with values the compiler cannot see.
[noinline] int opaque(int x, int y) { return x + y; }   // keeps the inputs out of constant folding
[noinline] bool incLess(int a) { return a + 1 < a; }
[noinline] int halfDouble(int a) { return (a + a) / 2; }
[noinline] bool sub8(uint8_t a, uint8_t b) { return b - a == uint8_t(2); }
[noinline] int shl8(uint8_t a) { return int(uint8_t(a << 1) >> 1); }
export __extern_cpp int main(int argc, NativeString* argv)
{
    int a = 2147483646 + argc;          // INT_MAX when run with no arguments
    uint8_t u = uint8_t(254 + argc);    // 255
    uint8_t one = uint8_t(argc);        // 1
    printf("a+1<a: %d (want 1)\n", incLess(a) ? 1 : 0);
    printf("(a+a)/2: %d (want -1)\n", halfDouble(a));
    printf("1-255==2 in uint8: %d (want 1)\n", sub8(u, one) ? 1 : 0);
    printf("uint8(255<<1)>>1: %d (want 127)\n", shl8(u));
    return 0;
}

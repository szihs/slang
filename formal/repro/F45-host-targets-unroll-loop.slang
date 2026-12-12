// Host-style C++ targets cannot compile an [unroll] loop: SLANG_UNROLL is not in the host prelude.
// Run:      slangc F45-host-targets-unroll-loop.slang -target exe -o unroll.exe
// Observed: error: use of undeclared identifier 'SLANG_UNROLL' (Apple clang, Mac; GCC 13.3, Linux).
//           The core module matrix select (core.meta.slang:1125-1136) has such a loop, so `c ? m : i`
//           with a matrix fails the same way. prelude/slang-cpp-prelude.h:441 defines the macro.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1. Same result on both.
// Not a regression test yet.

int opq(int v) { int r = 0; for (int i = 0; i < 2; i++) { if (i == 1) r = v; } return r; }
export __extern_cpp int main()
{
    int s = 0;
    int n = opq(4);
    [unroll]
    for (int i = 0; i < n; i++)
        s += i;
    printf("%d\n", s);
    return 0;
}

// Host-style C++ targets cannot compile an infinity constant.
// Run:      slangc F45-host-targets-infinity-constant.slang -target exe -o inf1.exe
// Expected: compiles and prints inf
// Observed: error: use of undeclared identifier 'SLANG_INFINITY' (Apple clang, Mac; GCC 13.3, Linux).
//           Same for -target sharedlib. Shader-style -target cpp compiles.
// Cause:    slang-emit-cpp.cpp:1115/1120 writes SLANG_INFINITY; prelude/slang-cpp-prelude.h:61-63 defines
//           it, prelude/slang-cpp-host-prelude.h does not.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1 (GCC 13.3, CUDA 12.9, GTX 1650).
// Not a regression test yet.

export __extern_cpp int main()
{
    float inf = 1.0f / 0.0f;
    printf("%f\n", inf);
    return 0;
}

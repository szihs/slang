// Same defect as F44 through -target exe.
// Run:      slangc F44-cpp-float-nan-constant-host-exe.slang -target exe -o nan1.exe && ./nan1.exe
//           (DYLD_LIBRARY_PATH / LD_LIBRARY_PATH = build/<config>/lib for slang-rt)
// Expected: 2143289344 (0x7fc00000)
// Observed: 0 with Apple clang on the Mac and GCC 13.3 on Linux.
// Mac: debug build at 986e2f3d82. Linux: release build at ea72807df1 (GCC 13.3, CUDA 12.9, GTX 1650).
// Not a regression test yet.

uint opq(uint v) { uint r = 0u; for (int i = 0; i < 2; i++) { if (i == 1) r = v; } return r; }
export __extern_cpp int main()
{
    float x = bit_cast<float>(opq(0x3f800000u)); // 1.0 at run time
    float y = x + (0.0f / 0.0f);                  // IEEE: NaN
    printf("%u\n", bit_cast<uint>(y));
    return 0;
}

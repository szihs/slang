// The same program as F22-slangi-bool-conversion.slang, with `export __extern_cpp int main()` so that it also builds
// as a native executable: slangc F22-slangi-bool-conversion-exe.slang -target exe -o p.exe, then run p.exe.
// slangi gives the same output for this file as for F22-slangi-bool-conversion.slang (dc29aa6389).
// slangi: conversion to bool keeps the low 32 bits.
// Run:      slangi F22-slangi-bool-conversion.slang
// Observed: bool(2u) == true is false; if (bool(w)) not taken for w = 2^32 or 2^63; bool(0.5f) false.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

export __extern_cpp int main()
{
    uint vals[3] = { 2u, 256u, 0u };
    for (int i = 0; i < 3; i++)
    {
        uint v = vals[i];
        bool b = bool(v);
        int taken = 0;
        if (b) taken = 1;
        printf("bool(%u): as int %d, (b == true) %d, branch taken %d\n", v, int(b), int(b == true), taken);
    }
    uint64_t big[2] = { 0x100000000ull, 0x8000000000000000ull };
    for (int i = 0; i < 2; i++)
    {
        uint64_t w = big[i];
        int t1 = 0; int t2 = 0;
        if (bool(w)) t1 = 1;
        if (!w) t2 = 1;
        printf("big[%d] (nonzero): if(bool(w)) taken %d, if(!w) taken %d\n", i, t1, t2);
    }
    float fs[2] = { 0.5f, 2.0f };
    for (int i = 0; i < 2; i++)
    {
        int t = 0;
        if (bool(fs[i])) t = 1;
        printf("fs[%d]: if(bool(f)) taken %d\n", i, t);
    }
    return 0;
}

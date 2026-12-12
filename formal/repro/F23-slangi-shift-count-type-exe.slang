// The same program as F23-slangi-shift-count-type.slang, with `export __extern_cpp int main()` so that it also builds
// as a native executable: slangc F23-slangi-shift-count-type-exe.slang -target exe -o p.exe, then run p.exe.
// slangi gives the same output for this file as for F23-slangi-shift-count-type.slang (dc29aa6389).
// slangi: shift count read with the left operand type.
// Run:      slangi F23-slangi-shift-count-type.slang
// Observed: uint64_t2(1,1) << uint2(1,2) gives (2, 1); expected (2, 4).
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

export __extern_cpp int main()
{
    uint counts[2] = { 1u, 2u };
    uint64_t ones[2] = { 1ull, 1ull };
    for (int i = 0; i < 1; i++)
    {
        vector<uint64_t, 2> a = vector<uint64_t, 2>(ones[i], ones[i + 1]);
        uint2 c = uint2(counts[i], counts[i + 1]);
        vector<uint64_t, 2> r = a << c;
        printf("uint64_t2(1,1) << uint2(1,2) = (%llu, %llu)\n", r.x, r.y);
        uint64_t s = ones[i] << counts[i + 1];
        printf("uint64_t(1) << uint(2) = %llu\n", s);
    }
    return 0;
}

// The same program as F23-slangi-shift-count-type.slang, with `export __extern_cpp int main()` so that it also builds
// as a native executable: slangc F23-slangi-shift-count-type-exe.slang -target exe -o p.exe, then run p.exe.
// slangi gives the same output for this file as for F23-slangi-shift-count-type.slang (dc29aa6389).
// slangi: shift count read with the left operand type.
// Run:      slangi F23-slangi-shift-count-type.slang
// Observed: uint2(1,1) << uint64_t2(1,2) gives (2, 1); expected (2, 4). The interpreter reads each
//           count as 4 bytes, so the second count is the high half of the first 64-bit count, which is 0.
//           This result is the same in each run, so the check uses this line.
// Observed: uint64_t2(1,1) << uint2(1,2) gives (2, 1) with the macOS debug build; expected (2, 4). Here the
//           interpreter reads each count as 8 bytes, so the second count comes from memory after the operand.
//           The Linux release build of dc29aa6389 gave 64 different second elements in 400 runs
//           (1 shifted by 0 to 63). The check does not use this line.
// Compiler at dc29aa6389. Not a regression test yet.

export __extern_cpp int main()
{
    uint counts[2] = { 1u, 2u };
    uint64_t ones[2] = { 1ull, 1ull };
    uint ones32[2] = { 1u, 1u };
    uint64_t wideCounts[2] = { 1ull, 2ull };
    for (int i = 0; i < 1; i++)
    {
        vector<uint64_t, 2> a = vector<uint64_t, 2>(ones[i], ones[i + 1]);
        uint2 c = uint2(counts[i], counts[i + 1]);
        vector<uint64_t, 2> r = a << c;
        printf("uint64_t2(1,1) << uint2(1,2) = (%llu, %llu)\n", r.x, r.y);
        uint2 b = uint2(ones32[i], ones32[i + 1]);
        vector<uint64_t, 2> w = vector<uint64_t, 2>(wideCounts[i], wideCounts[i + 1]);
        uint2 q = b << w;
        printf("uint2(1,1) << uint64_t2(1,2) = (%u, %u)\n", q.x, q.y);
        uint64_t s = ones[i] << counts[i + 1];
        printf("uint64_t(1) << uint(2) = %llu\n", s);
    }
    return 0;
}

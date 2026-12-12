// The same program as F23-slangi-shift-oob.slang, with `export __extern_cpp int main()` so that it also builds
// as a native executable: slangc F23-slangi-shift-oob-exe.slang -target exe -o p.exe, then run p.exe.
// slangi gives the same output for this file as for F23-slangi-shift-oob.slang (dc29aa6389).
// slangi: 64-bit shift by a narrower constant reads past the constants section.
// Run:      slangi F23-slangi-shift-oob.slang
// Observed: VM operand access out of bounds in constants section: offset=24 size=8 sectionSize=31.
//           (exit code 5; 986e2f3d82, and the same on a build of a9c6ff78e4 from 2026-07-14)
// Expected: 8, which a native executable built with -target exe prints.
// The one-byte count is read with the left operand's eight-byte type. Whether that read runs past
// the end depends on what else is in the constants section: with a longer format string the same
// shift prints a value and does not abort.

export __extern_cpp int main()
{
    uint64_t one = 1;
    for (int i = 0; i < 1; i++) one = one + uint64_t(i);
    uint64_t r = one << uint8_t(3);
    printf("%llu\n", r);
    return 0;
}

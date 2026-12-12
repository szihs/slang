// F39, new form: a bit field whose backing word is 8 or 16 bits reads back wrong on the C-like targets.
// Run:      slangc F39-bit-field-narrow-backing-exe.slang -target exe -o x -Xgenericcpp -I<repo>/include
//           && DYLD_LIBRARY_PATH=<build>/lib ./x
// Observed: 21 2 7 30 (Mac debug build at 986e2f3d82, the July build a9c6ff78e4).
// Expected: -3 -2 7 -2, which slangi prints.
// Cause:    the emitted C++ is `int32_t((int16_t(backing) << int(13)) >> int(13))`; C promotes the
//           operands to int, so the left shift does not drop the bits above bit 15 and the right
//           shift neither sign-extends nor masks. Lean: Slang.Init.BitField.getter_eq_read_signed
//           proves the shift pair correct at the backing width, and c_promotion_counterexample
//           gives the 32-bit failure.
struct S16 { int16_t a : 3; int16_t b : 2; };
struct S8 { int8_t a : 2; uint8_t b : 3; };
export __extern_cpp int main()
{
    S16 s = {};
    s.a = -3;
    s.b = -2;
    S8 t = {};
    t.a = 2;
    t.b = 7;
    printf("%d %d %d %d\n", int(s.a), int(s.b), int(t.b), int(t.a));
    return 0;
}

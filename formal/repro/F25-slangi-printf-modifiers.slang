// slangi printf: %ld reads 32 bits; flags +, space, # and lengths h, hh are not parsed.
// Run:      slangi F25-slangi-printf-modifiers.slang
// Observed: %ld of -7 prints 4294967289; "%+d %05d ..." prints "d 00005 ..." with later arguments shifted.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

void main()
{
    int64_t big = -5000000000;
    int64_t small = -7;
    int16_t h = -3;
    printf("ld: %ld|\n", small);
    printf("ld big: %ld|\n", big);
    printf("lld big: %lld|\n", big);
    printf("hd: %hd|\n", h);
    printf("e: %e|\n", 1234.5);
    printf("g: %g %g|\n", 0.0001, 1e20);
    printf("flags: %+d %05d %-4d %x %X %o %c|\n", 5, 42, 7, 255, 255, 8, 65);
    printf("prec: %.3f %8.2f %.0f|\n", 3.14159, 2.5, 2.5);
}

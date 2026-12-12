// F36: the implicit conversion int8_t -> uint changes a negative value and gives no diagnostic.
// Run:      slangi F36-int8-to-uint-value.slang
// Observed on the Mac debug build at dc29aa6389: prints "4294967295 -1", no warning.
void main()
{
    int8_t a = int8_t(-1);
    uint b = a;
    int c = a;
    printf("%u %d\n", b, c);
}

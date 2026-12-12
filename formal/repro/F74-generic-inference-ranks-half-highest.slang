// When a generic type parameter is inferred from a half and an integer, half wins, also against
// int64_t. The spec's promotion ranks (generics.md:404-411) run from int8_t to double and do
// not mention half.
// Run:      slangc F74-generic-inference-ranks-half-highest.slang -target exe -o x && ./x
// Observed: 11 4096, with warning E30081 (implicit conversion not recommended)   (986e2f3d82)
//           sumT(half(0), 4097) is computed in half, where 4097 is not representable.
T sumT<T : IArithmetic>(T a, T b) { return a + b; }
int code<T>(T a) { if (T is half) return 11; if (T is int64_t) return 7; return 0; }
int pickT<T>(T a, T b) { return code(a); }
export __extern_cpp int main()
{
    printf("%d %d\n", pickT(half(1), int64_t(1)), int(sumT(half(0), 4097)));   // 11 4096
    return 0;
}

// The spec says a `static const` interface requirement can only be int or bool, while its own
// example uses int8_t (types-interface.md:339). The compiler accepts every integer type and
// bool. For float it reports E30306 "'static const' requirement can only have int or bool type".
// Run:      slangc F74-static-const-requirement-types.slang -target exe -o x && ./x
// Observed: 8      (986e2f3d82)
interface I { static const int8_t a; static const uint64_t b; static const bool c; }
struct S : I { static const int8_t a = 3; static const uint64_t b = 4; static const bool c = true; }
int g<T : I>() { return int(T.a) + int(T.b) + (T.c ? 1 : 0); }
export __extern_cpp int main() { printf("%d\n", g<S>()); return 0; }

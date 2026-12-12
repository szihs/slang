// F76 control: the same requirement read through a type parameter, not through an interface value.
// Run:      slangc F76-static-const-through-generic.slang -target exe -o x && ./x
// Observed: 3 / 5   (dc29aa6389, Mac debug, no assert)
[noinline] void emit(int v) { printf("%d\n", v); }
interface I { static const int K; }
struct S : I { static const int K = 3; }
struct S2 : I { static const int K = 5; }
int f<T : I>(T t) { return T.K; }
export __extern_cpp int main() { emit(f(S())); emit(f(S2())); return 0; }

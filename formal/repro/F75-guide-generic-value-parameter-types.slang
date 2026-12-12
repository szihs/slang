// F75 (5): generic value parameters of type int8_t, uint64_t, bool and an enum are accepted.
// User guide chapter 6 says "integer, bool, and enum types" in one place and
// "The only types of generic value parameters are `int`, `uint`, and `bool`" in a note.
// Run:      slangc F75-guide-generic-value-parameter-types.slang -target exe -o x && ./x
// Observed: 3 4 1 2   (dc29aa6389, Mac debug)
enum Color { Red = 1, Green = 2 }
int a<let n : int8_t>() { return n; }
int b<let n : uint64_t>() { return int(n); }
int c<let n : bool>() { return n ? 1 : 0; }
int d<let n : Color>() { return int(n); }
export __extern_cpp int main() { printf("%d %d %d %d\n", a<3>(), b<4>(), c<true>(), d<Color.Green>()); return 0; }

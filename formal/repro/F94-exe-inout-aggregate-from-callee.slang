// The -target exe form of F94-slangi-inout-aggregate-from-callee.slang.
// Run:      slangc F94-exe-inout-aggregate-from-callee.slang -target exe -o x && ./x
// Observed: prints 50.
void f(inout uint c[4]) { c[2] = 50u; }
void case0() { uint s[4]; s[0]=1u; s[1]=2u; s[2]=3u; s[3]=4u; f(s); printf("%u\n", s[2]); }
export __extern_cpp int main() { case0(); return 0; }

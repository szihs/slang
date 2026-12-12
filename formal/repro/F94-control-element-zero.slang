// Control for F94: the same call from a helper works on slangi when the callee writes element 0.
// Run:      slangi F94-control-element-zero.slang
// Observed: prints 50. The address of c[0] is equal to the pointer in the parameter.
void f(inout uint c[4]) { c[0] = 50u; }
void case0() { uint s[4]; s[0]=1u; s[1]=2u; s[2]=3u; s[3]=4u; f(s); printf("%u\n", s[0]); }
void main() { case0(); }

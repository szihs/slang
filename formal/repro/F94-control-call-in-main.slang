// Control for F94: the same inout array call written in main() works on slangi.
// Run:      slangi F94-control-call-in-main.slang
// Observed: prints 50.
void f(inout uint c[4]) { c[2] = 50u; }
void main() { uint s[4]; s[0]=1u; s[1]=2u; s[2]=3u; s[3]=4u; f(s); printf("%u\n", s[2]); }

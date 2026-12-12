// Other ways #if differs from C. Each line pair prints which branch was taken.
// Run:      slangc -E F60-if-other-differences-from-c.slang     (compare: clang -E -P -x c)
// Observed at 986e2f3d82 (slang / clang):
//   A  0x100000000              F / T     values are 32-bit
//   B  2147483647 + 1 > 0       F / T
//   C  (1<<31) < 0              T / F
//   D  -1 > 0u                  F / T     no unsigned arithmetic
//   E  0X10                     F / T     stringToInt reads only a lowercase 0x prefix
//   F  0b11                     F / T
//   G  4294967296 == 0          T / F
//   H  010 == 8                 F / T     010 is 10 in #if and 8 in code
// Not in this file because each stops the preprocessor:
//   #if 1 ? 1 : 0               error E15103 (no ?:)
//   #if +1                      error E15201 (no unary plus)
//   #if 0 && (1/0)              error E15202 (the unevaluated operand is evaluated)
//   #if 1 || (1/0)              error E15202
// Public issue shader-slang/slang#13545 (open) covers E to H and the 32-bit value type.
#if 0x100000000
A T
#else
A F
#endif
#if 2147483647 + 1 > 0
B T
#else
B F
#endif
#if (1<<31) < 0
C T
#else
C F
#endif
#if -1 > 0u
D T
#else
D F
#endif
#if 0X10
E T
#else
E F
#endif
#if 0b11
F T
#else
F F
#endif
#if 4294967296 == 0
G T
#else
G F
#endif
#if 010 == 8
H T
#else
H F
#endif

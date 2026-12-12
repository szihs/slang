// [Flags] enum: the case after one whose value is 0 gets 1; the spec's rule gives 0.
// Spec:     types-enum.md:52-56: with [Flags] "the provided value is the previous enumerator's value
//           left-shifted by 1, and the default value for the first enumerator is 1."
// Run:      slangi F100-flags-enum-value-after-zero.slang
// Observed: 1 2 4 8 0 1 3 6: `[Flags] enum G { None = 0, A }` gives A = 1 (0 << 1 is 0).
//           The compiler does this on purpose (_incrementEnumerator in slang-check-decl.cpp).
//           Same on the Linux release build and on the July build.
[noinline] void emit(int v) { printf("%d\n", v); }
[Flags] enum F { A, B, C, D }
[Flags] enum G { None = 0, A }
[Flags] enum H { X = 3, Y }
void main() { emit(int(F.A)); emit(int(F.B)); emit(int(F.C)); emit(int(F.D)); emit(int(G.None)); emit(int(G.A)); emit(int(H.X)); emit(int(H.Y)); }

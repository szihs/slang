// The spec says expand/each parameters must come after all other parameters (generics.md:281).
// This declaration is accepted; only a call fails, with E30438 "wrong number of arguments in
// call to generic function".
// Run:      slangc F74-pack-parameter-not-last.slang
// Observed: exit 0, no diagnostic      (986e2f3d82)
void f<each T>(expand each T a, int last) { }

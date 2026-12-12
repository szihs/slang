// F74: the declaration of F74-pack-parameter-not-last.slang is accepted, but a call to it fails.
// Run:      slangc F74-pack-parameter-not-last-call.slang -target exe -o x
// Observed: error E30438 at the call   (dc29aa6389, Mac debug)
void f<each T>(expand each T a, int last) { }
export __extern_cpp int main() { f(1, 2.0, 3); return 0; }

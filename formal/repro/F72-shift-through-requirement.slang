// F72 control: the requirements shl and shr of ILogical work when they are called by name.
// Run:      slangc F72-shift-through-requirement.slang -target exe -o x && ./x
// Observed: 6 4   (dc29aa6389, Mac debug)
T shl1<T : IInteger>(T v) { return v.shl(1); }
T shr1<T : ILogical>(T v) { return v.shr(1); }
export __extern_cpp int main() { printf("%d %d\n", shl1(3), shr1(8)); return 0; }

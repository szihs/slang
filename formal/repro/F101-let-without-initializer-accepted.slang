// `let x : int;` with no initial value is accepted; the spec says it is an error.
// Spec:     declarations.md:97: "It is an error to declare a variable with `let` without an
//           initial-value expression."
// Run:      slangc F101-let-without-initializer-accepted.slang -target cpp -o x.cpp   (also with -std 2026)
//           slangi F101-let-without-initializer-accepted.slang
// Observed: exit 0; the only diagnostic is warning E41016 "use of uninitialized variable" at the
//           read, none at the declaration. slangi prints whatever was in memory (-1 on the Mac,
//           809933640 on Linux). The value can never be set: `x = 3;` is error E30011.
//           Same on the Linux release build and on the July build.
[noinline] void emit(int v) { printf("%d\n", v); }
export __extern_cpp int main() { let x : int; emit(x); return 0; }

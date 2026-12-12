// The default value of a `const` data member is never applied.
// Spec:     types-struct.md:110-112: with a constructor, "the default initializer of a non-static data
//           member specifies the initial value of the data member. A constructor may override this,
//           unless the member is `const`."
// Run:      slangi F97-const-member-default-not-applied.slang
// Observed: slangi prints 4 -1 335544352 7 335544352 335544353 335544352 (the `c` values are whatever
//           was in memory; they change from run to run and from build to build). With `export
//           __extern_cpp int main()` and -target exe the same program prints 4 0 0 7 0 0 0.
//           The compiler warns E41020 "exiting constructor without initializing field 'c'" and
//           E41021 "default initializer for 'U' will not initialize field 'c'".
//           Same on the Linux release build and on the July build.
// Expected: 4 3 3 7 3 4 3.
[noinline] void emit(int v) { printf("%d\n", v); }
struct T { int a = 1; const int c = 3; __init() { a = 4; } }
struct U { int a = 1; const int c = 3; }
struct V { const int c = 3; int a; __init(int x) { a = x + c; } }
void main() { T t; emit(t.a); emit(t.c); U u = {}; emit(u.c); U w = {7}; emit(w.a); emit(w.c); V v = V(1); emit(v.a); emit(v.c); }

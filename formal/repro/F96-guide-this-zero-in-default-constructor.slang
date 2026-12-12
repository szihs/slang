// The user guide's `this = {};` inside a default constructor does not compile.
// Guide:    docs/user-guide/02-conventional-features.md:1310-1316, "Slang allows calling a
//           default-initializer inside a default-constructor": __init() { this = {}; //zero-initialize `this` }
// Run:      slangc F96-guide-this-zero-in-default-constructor.slang -target cpp -o x.cpp
//           slangc F96-guide-this-zero-in-default-constructor.slang -target spirv -o x.spv
//           slangi F96-guide-this-zero-in-default-constructor.slang
// Observed: cpp and exe: error[E99997] "unexpected: circularity during codegen" (also with
//           SLANG_ASSERT=release-assert-only, on the Linux release build and on the July build).
//           spirv and metal: error[E55201] "recursion not allowed". slangi prints nothing and was
//           stopped after 20 seconds. The `{}` calls __init() again, so the constructor calls itself.
//           The guide's own shape with no member defaults (struct Foo { int a; int b; __init() { this = {}; } })
//           fails the same way.
// Expected: 0 0 3 by the guide.
[noinline] void emit(int v) { printf("%d\n", v); }
struct T { int a = 7; int b; int c; __init() { this = {}; c = 3; } }
export __extern_cpp int main() { T t; emit(t.a); emit(t.b); emit(t.c);  return 0; }

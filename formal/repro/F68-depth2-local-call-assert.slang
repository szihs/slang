// F68 boundary: a local of the deep interface type, then a call on it (the shape of #14537).
// Run:      slangc F68-depth2-local-call-assert.slang -target exe -o x
// Observed: error E99997, assert failure: slang-ir.cpp(9261): other   (986e2f3d82; same on spirv and slangi)
//           That is the Mac debug build. With SLANG_ASSERT=release-assert-only, and on the Linux release
//           build at ea72807df1, slangc segfaults instead (exit 139).
// Boundary found by a grid of 2,457 programs (depth 0-4, three chain shapes, seven requirement kinds,
// nine uses, three value sources): at depth 2 or more a call on the deep-typed value, passing it to a
// parameter of a base interface, and passing it to a generic T : I0 all segfault; depth 0 and 1 work;
// `I0 a = t;` then a call, returning it, storing it in a field or array, and as/is all work.
[noinline] void emit(int v) { printf("%d\n", v); }
interface I0 { int a(); }
interface I1 : I0 { }
interface I2 : I1 { }
struct S : I2 { int a() { return 3; } }
export __extern_cpp int main() { S s; I2 c = s; emit(c.a()); I2 e = s; I0 b = e; emit(b.a()); return 0; }

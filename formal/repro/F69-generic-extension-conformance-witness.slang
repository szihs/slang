// F69, second shape: a generic extension supplies the conformance to I, and the type has its own m.
// Run:      slangc F69-generic-extension-conformance-witness.slang -target exe -o x && ./x
//           (DYLD_LIBRARY_PATH or LD_LIBRARY_PATH must name the build's lib directory)
// Observed: 2 / 3 / 3 / 3   (direct call, generic over J, generic over I, interface value; slangi the same)
// Expected: 2 everywhere: "the one in the concrete type takes precedence" (types-extension.md:296-298).
// Lean: Slang.Generics.Ext.gconf_shadow_disagrees. Public issue #8665 (open) reports the plain F69 shape.
[noinline] void emit(int v) { printf("%d\n", v); }
interface J { int k(); }
interface I { int m(); }
struct S : J { int k() { return 0; } int m() { return 2; } }
extension<T : J> T : I { int m() { return 3; } }
int viaJ<T : J>(T t) { return t.m(); }
int viaI<T : I>(T t) { return t.m(); }
int dynI(I t) { return t.m(); }
export __extern_cpp int main() { S s; emit(s.m()); emit(viaJ(s)); emit(viaI(s)); emit(dynI(s)); return 0; }

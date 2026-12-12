// A type has its own member m, and a generic extension of every type that conforms to I also
// has m. The direct call uses the type's own member; the same call through a generic uses the
// extension's.
// Run:      slangc F69-generic-extension-member-shadows-own-member.slang -target exe -o x && ./x
//           (DYLD_LIBRARY_PATH or LD_LIBRARY_PATH must name the build's lib directory)
// Observed: 2 / 3      (986e2f3d82 Mac, ea72807df1 Linux; slangi gives the same)
// The spec says: "If multiple declarations share the same signature, the one in the concrete
// type takes precedence." (types-extension.md:296-298, spec at 969c10a)
// Lean: Slang.Generics.shadow_disagrees (substitution gives 2, dictionary passing gives 3).
interface I { int k(); }
struct S : I { int k() { return 0; } int m() { return 2; } }
extension<T : I> T { int m() { return 3; } }
int viaG<T : I>(T t) { return t.m(); }
export __extern_cpp int main()
{
    S s;
    printf("%d\n", s.m());     // 2
    printf("%d\n", viaG(s));   // 3
    return 0;
}

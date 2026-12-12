// A constructor added to an enum by an extension is not called; the plain enum conversion runs instead.
// Run:      slangc F80-enum-extension-constructor-ignored.slang -target exe -o x && ./x
//           (DYLD_LIBRARY_PATH or LD_LIBRARY_PATH must name the build's lib directory)
// Observed: 42 / 84   (enum, then the same constructor on a struct extension; slangi the same)
// Expected: 84 / 84. The spec's own example says `tmp = TestEnum(AnotherEnum.SomeValue); // 42 * 2` and
//           `output[6] = tmp; // 84` (types-extension.md:284-285).
[noinline] void emit(int v) { printf("%d\n", v); }
enum TestEnum { Zero = 0, One = 1 }
enum AnotherEnum { SomeValue = 42 }
extension TestEnum
{
    __init(AnotherEnum other) { int underlying = other; this = (TestEnum)(underlying * 2); }
}
struct W { int v; }
extension W { __init(AnotherEnum other) { v = int(other) * 2; } }
export __extern_cpp int main()
{
    TestEnum t = TestEnum(AnotherEnum.SomeValue);  // spec types-extension.md:262-263: 42 * 2
    emit(int(t));
    W w = W(AnotherEnum.SomeValue);
    emit(w.v);
    return 0;
}

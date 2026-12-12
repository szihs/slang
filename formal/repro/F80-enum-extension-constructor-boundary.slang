// F80 boundary: an extension constructor of an enum is called when its parameter is a struct or when
// it has two parameters, but not when its one parameter is another enum.
// Run:      slangc F80-enum-extension-constructor-boundary.slang -target exe -o x && ./x
// Observed: 42 / 22 / 7   (dc29aa6389, Mac debug). Expected: 84 / 22 / 7.
[noinline] void emit(int v) { printf("%d\n", v); }
enum TestEnum { Zero = 0, One = 1 }
enum AnotherEnum { SomeValue = 42 }
struct W { int v; }
extension TestEnum
{
    __init(AnotherEnum other) { int underlying = other; this = (TestEnum)(underlying * 2); }
    __init(W w) { this = (TestEnum)(w.v * 2); }
    __init(int a, int b) { this = (TestEnum)(a + b); }
}
export __extern_cpp int main()
{
    emit(int(TestEnum(AnotherEnum.SomeValue)));
    W w; w.v = 11; emit(int(TestEnum(w)));
    emit(int(TestEnum(3, 4)));
    return 0;
}

// F75 (4): user guide chapter 6 says that this assignment "is not supported by the Slang compiler today".
// Run:      slangc F75-guide-assign-other-type-to-interface-variable.slang -target exe -o x && ./x
// Observed: compiles, prints 3 then 34   (dc29aa6389, Mac debug)
interface ITransform { int apply(int v); }
struct Type1Transform : ITransform { int apply(int v) { return v + 1; } }
struct Type2Transform : ITransform { int apply(int v) { return v * 17; } }
export __extern_cpp int main()
{
    ITransform t = Type1Transform();
    printf("%d\n", t.apply(2));
    t = Type2Transform();
    printf("%d\n", t.apply(2));
    return 0;
}

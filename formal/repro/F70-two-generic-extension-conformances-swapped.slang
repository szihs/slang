// F70 control: the file F70-two-generic-extension-conformances.slang with the base list of S swapped.
// Run:      slangc F70-two-generic-extension-conformances-swapped.slang -target exe -o x && ./x
// Observed: 2   (dc29aa6389, Mac debug). The original order `struct S : IA, IB` prints 1.
interface IA {}
interface IB {}
interface IFoo { int foo(); }
struct S : IB, IA { }
extension<T : IA> T : IFoo { int foo() { return 1; } }
extension<T : IB> T : IFoo { int foo() { return 2; } }
int helper<T : IFoo>(T obj) { return obj.foo(); }
export __extern_cpp int main() { S s; printf("%d\n", helper(s)); return 0; }

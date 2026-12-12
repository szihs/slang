// The type of `int && int` depends on where it appears and on a compiler option.
// Run:      slangc F33-logical-and-type-depends-on-context.slang -target spirv-asm -stage compute -entry main -o x.spvasm
//           and again with -disable-short-circuit
// Observed: line "static const Z_ s" reports "got 'int'"; the line in t() reports "got 'bool'"
//           (with two E30081 warnings). With -disable-short-circuit both report 'int'.
//           The second file in this pair shows that `static const bool s = 2 && 4;` is
//           rejected with E31226 (not a compile-time constant).
// Spec:     expressions-operators.md:85 gives `T operator && (T lhs, T rhs)`.
// Source:   slang-check-expr.cpp:5361-5378 coerces scalar operands to bool; short-circuiting is
//           off for static const initializers (slang-check-decl.cpp:4077) and the generic
//           T operator&&(T, T) at core.meta.slang:3869 is used instead.
// Compiler at 986e2f3d82 (Mac debug) and ea72807df1 (Linux release): same result. Not a regression test yet.

struct Z_ {};
static const int a = 2;
static const int b = 1;
static const Z_ s = a && b;
void t(int x, int y)
{
    Z_ z = x && y;
}
void main() {}

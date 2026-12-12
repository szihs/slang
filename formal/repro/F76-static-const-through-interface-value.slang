// A debug build of the compiler aborts on a `static const` interface requirement read through a value
// of the interface type. A release build compiles the program and prints the right values.
// Run:      slangc F76-static-const-through-interface-value.slang -target exe -o x && ./x
//           (DYLD_LIBRARY_PATH or LD_LIBRARY_PATH must name the build's lib directory)
// Observed: debug build at 986e2f3d82 (Mac): error E99997, assert failure:
//           slang-ir-insts-info.cpp(47): !"Invalid op"  (getIROpInfo called with an opcode out of range).
//           The same build with SLANG_ASSERT=release-assert-only, and the Linux release build at
//           ea72807df1: 3 then 5, which is correct.
// The debug assert appears on spirv, metal, wgsl, cpp and slangi too, at every inheritance depth from
// 0 to 4, and for a generic g<T : I>(x) when x is an interface value.
// Public issue #12430 (open) is related: an internal error for a static method reached this way.
[noinline] void emit(int v) { printf("%d\n", v); }
interface I { static const int K; }
struct S : I { static const int K = 3; }
struct S2 : I { static const int K = 5; }
int f(I t) { return t.K; }
export __extern_cpp int main() { emit(f(S())); emit(f(S2())); return 0; }

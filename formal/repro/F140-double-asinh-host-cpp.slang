// asinh, acosh and atanh of a double do not compile on the host C++ target, no autodiff involved:
// prelude/slang-cpp-scalar-intrinsics.h declares F64_asinh/F64_acosh/F64_atanh only in the
// SLANG_LLVM branch (:347-349); the other branch (#else at :397) defines F64_sinh, F64_cosh etc.
// but not these three, while F32_asinh/F32_acosh/F32_atanh exist (:188-199).
// slangc double-asinh-cpu.slang -target exe -o a.exe -Xgenericcpp -I<repo>/include
//   -> clang: error: use of undeclared identifier 'F64_asinh'   (expected: prints 0.881374 1.31696 0.549306)
[noinline] double f(double x) { return asinh(x); }
[noinline] double g(double x) { return acosh(x); }
[noinline] double h(double x) { return atanh(x); }
export __extern_cpp int main()
{
    printf("%g %g %g\n", f(1.0), g(2.0), h(0.5));
    return 0;
}

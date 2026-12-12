// printf after a loop loses its arguments on the C-like emitters.
// Run:      slangc F53-printf-after-loop-drops-arguments.slang -target exe -o t.exe && ./t.exe
//           (DYLD_LIBRARY_PATH / LD_LIBRARY_PATH must include the build's lib directory)
//           slangc F53-printf-after-loop-drops-arguments.slang -target cpp      # read the printf line
// Expected: a1 6
// Observed: a1 <stack garbage>, e.g. "a1 1830103024". The emitted C++ is `printf("a1 %d\n");`.
//           slangi prints "a1 6".
// Cause:    slang-emit-c-like.cpp:3249-3267 flattens the argument tuple only when the operand is an
//           IRMakeStruct. After a loop the tuple is a local variable, and nothing is emitted for it.
// Public issue #11157 (closed as completed on 2026-05-29) reports this for C++ and LLVM. The merged
// fix, #11159, changed the LLVM emitter only; the pull request that covered C++, #11162, was closed
// without merging.
// Mac: debug build at 986e2f3d82 (Apple clang). Linux: release build at ea72807df1 (GCC 13.3).
// Not a regression test yet.
export __extern_cpp int main()
{
    int s = 0;
    for (int i = 0; i < 4; i++)
        s += i;
    printf("a1 %d\n", s);
    return 0;
}

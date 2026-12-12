// Control for F140: asinh, acosh and atanh of a float compile on the host C++ target.
// slangc F140-control-float-asinh-host-cpp.slang -target exe -o ac.exe -Xgenericcpp -I<repo>/include && ./ac.exe
// Expected: "0.881374 1.31696 0.549306"
[noinline] float f(float x) { return asinh(x); }
[noinline] float g(float x) { return acosh(x); }
[noinline] float h(float x) { return atanh(x); }
export __extern_cpp int main()
{
    printf("%g %g %g\n", f(1.0), g(2.0), h(0.5));
    return 0;
}

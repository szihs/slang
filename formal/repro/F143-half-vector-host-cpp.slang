// half vector multiply on the host C++ target, no autodiff involved.
// slangc half-vec-cpu.slang -target exe -o h.exe -Xgenericcpp -I<repo>/include
[noinline] half3 m(half3 a, half3 b) { return a * b; }
export __extern_cpp int main()
{
    half3 r = m(half3(1.0h, 2.0h, 3.0h), half3(2.0h, 2.0h, 2.0h));
    printf("%f %f %f\n", float(r.x), float(r.y), float(r.z));
    return 0;
}

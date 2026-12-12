// Control for F143: the same multiply on half scalars compiles and runs on the host C++ target.
// slangc F143-control-half-scalar-host-cpp.slang -target exe -o hs.exe -Xgenericcpp -I<repo>/include
// Prints "2.000000 4.000000 6.000000".
[noinline] half m(half a, half b) { return a * b; }
export __extern_cpp int main()
{
    half3 r = half3(m(1.0h, 2.0h), m(2.0h, 2.0h), m(3.0h, 2.0h));
    printf("%f %f %f\n", float(r.x), float(r.y), float(r.z));
    return 0;
}

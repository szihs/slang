// dst() on the host C++ target: the generated C++ calls dst(), and the C++ prelude has no dst.
// slangc F141-dst-host-cpp.slang -target exe -o d.exe -Xgenericcpp -I<repo>/include
// Expected (HLSL definition of dst): prints "1.000000 12.000000 3.000000 7.000000".
[noinline] float4 f(float4 a, float4 b) { return dst(a, b); }
export __extern_cpp int main()
{
    float4 r = f(float4(1, 2, 3, 4), float4(5, 6, 7, 7));
    printf("%f %f %f %f\n", r.x, r.y, r.z, r.w);
    return 0;
}

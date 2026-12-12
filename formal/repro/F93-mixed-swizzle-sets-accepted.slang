// The spec says a swizzle takes its letters from one set (xyzw or rgba); the compiler accepts a mix.
// Run:      slangc F93-mixed-swizzle-sets-accepted.slang -target exe -o x && DYLD_LIBRARY_PATH=<build>/lib ./x
// Observed: compiles; prints 1 2 1 4 7 8. DXC rejects `v.xg` in HLSL source ("vector component names
//           cannot mix 'xyzw' and 'rgba'").
// Spec:     expressions-member-access.md:52.
// Mac debug build at 986e2f3d82.
[noinline] void emit(int v) { printf("%d\n", v); }
export __extern_cpp int main()
{
    int4 v = int4(1, 2, 3, 4);
    int2 a = v.xg; int2 b = v.rw;
    v.ry = int2(7, 8);
    emit(a.x); emit(a.y); emit(b.x); emit(b.y); emit(v.x); emit(v.y);
    return 0;
}

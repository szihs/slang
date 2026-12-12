// The -target exe form of F95-global-inout-two-answers.slang.
// Run:      slangc F95-global-inout-two-answers-exe.slang -target exe -o x && DYLD_LIBRARY_PATH=<build>/lib ./x
// Observed: 18 9 (by reference). Copy-in and copy-out, the spec's rule, gives 9 4.
[noinline] void emit(uint v) { printf("%u\n", v); }
[noinline] uint id(uint x) { return x; }
static uint g;
static uint h;
[noinline] void f(inout uint p) { p = p + 5u; g = g * 2u; }
[noinline] void r(inout uint p) { p = p + 5u; h = g; }
export __extern_cpp int main()
{
    g = id(4u); f(g); emit(g);
    g = id(4u); r(g); emit(h);
    return 0;
}

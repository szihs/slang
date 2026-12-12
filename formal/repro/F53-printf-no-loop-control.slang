// Control for F53: the same program without the loop.
// Run:      slangc F53-printf-no-loop-control.slang -target exe -o c.exe && ./c.exe
// Observed on the Mac debug build at dc29aa6389: prints "a1 6". The emitted C++ is printf("a1 %d\n", s).
export __extern_cpp int main()
{
    int s = 0 + 1 + 2 + 3;
    printf("a1 %d\n", s);
    return 0;
}

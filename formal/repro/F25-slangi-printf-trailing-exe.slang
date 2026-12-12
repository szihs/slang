// The same program as F25-slangi-printf-trailing.slang, with `export __extern_cpp int main()` so that it also builds
// as a native executable: slangc F25-slangi-printf-trailing-exe.slang -target exe -o p.exe, then run p.exe.
// slangi gives the same output for this file as for F25-slangi-printf-trailing.slang (dc29aa6389).
// slangi printf drops a conversion or %% that ends the format string.
// Run:      slangi F25-slangi-printf-trailing.slang
// Observed: Prints "a=|", "b=|", "100|"; C printf prints "a=42|", "b=1.500000|", "100%|".
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

// slangi drops a conversion that ends the format string.
export __extern_cpp int main()
{
    int x = 42;
    float y = 1.5;
    printf("a=%d", x);
    printf("|\n");
    printf("b=%f", y);
    printf("|\n");
    printf("100%%");
    printf("|\n");
    return 0;
}

// A lambda inside a [mutating] method may assign a member of `this`; the write is lost.
// Guide:    docs/user-guide/03-convenience-features.md:1262-1267: "Captured variables are read-only
//           inside the lambda body. Attempting to assign to a captured variable is an error".
// Run:      slangc F110-lambda-in-mutating-method-writes-this-member.slang -target exe -o x -Xgenericcpp -I<repo>/include
//           && DYLD_LIBRARY_PATH=<build>/lib ./x          (slangi runs the same file)
// Observed: no diagnostic; prints 7 then 3: the lambda returns the value it wrote, and h.m is
//           unchanged, so the write went to the lambda's own copy of `this`. Same on slangi, on
//           the Linux release build at ea72807df1 and on the July build a9c6ff78e4.
//           The same lambda in a method that is not [mutating] is rejected with E30011
//           "left of '=' is not an l-value", and so is an assignment to a captured local.
// Mac debug build at 986e2f3d82.
[noinline] void emit(int v) { printf("%d\n", v); }
struct H
{
    int m;
    [mutating] int run(int y0)
    {
        let f = (int y) => { m = y; return m; };
        return f(y0);
    }
}
export __extern_cpp int main()
{
    H h = { 3 };
    int r = h.run(7);
    emit(r);
    emit(h.m);
    return 0;
}

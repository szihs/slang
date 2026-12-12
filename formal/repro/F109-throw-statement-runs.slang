// F109: the user guide chapter 02 says "Slang does not support the C++ `throw` keyword".
// This program uses a `throw` statement as chapter 03 and the specification describe it.
// Run:      slangi F109-throw-statement-runs.slang
//           slangc F109-throw-statement-runs.slang -target hlsl -entry main -stage compute -o x.hlsl
enum MyError
{
    Failure,
    CatastrophicFailure
}

int f(int x) throws MyError
{
    if (x > 2)
        throw MyError.CatastrophicFailure;
    return 42;
}

void main()
{
    do
    {
        let r = try f(1);
        printf("result %d\n", r);
        let s = try f(5);
        printf("result %d\n", s);
    }
    catch (e : MyError)
    {
        printf("caught\n");
    }
}

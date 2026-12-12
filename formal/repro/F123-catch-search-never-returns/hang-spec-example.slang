// Command (from this folder): timeout 60 slangc hang-spec-example.slang -target spirv -o x.spv
// The example of statements-do-catch.md:46-122 copied verbatim. Expected: compiles. Observed: never finishes (killed at 60 s).
struct ErrorObject
{
}

enum ErrorCode
{
    SomeError = 3,
    AnotherError = 4
}

void f0(uint v) throws ErrorObject
{
    if (v == 1)
        throw ErrorObject();
}

void f1(uint v) throws ErrorObject
{
    if (v == 2)
        throw ErrorObject();
}

void g(uint v) throws ErrorCode
{
    if (v == 3)
        throw ErrorCode.SomeError;
    if (v == 4)
        throw ErrorCode.AnotherError;
}

void h(uint v) throws uint
{
    if (v >= 5 && v <= 7)
        throw v;
}

void errorHandlingFunction(uint v) throws ErrorCode
{
    do
    {
        try f0(v); // may throw ErrorObject (handled below)
        try f1(v); // may throw ErrorObject (handled below)
        try g(v);  // may throw ErrorCode (not handled below,
                   // propagates to the caller)
        try h(v);  // may throw uint (handled below)
    }
    catch (err : ErrorObject)
    {
        // TODO: handle error from f0() or f1()
    }
    catch (err : int)
    {
        // unreachable block (no implicit conversions)
    }
    catch (uint err) // traditional declaration style is also allowed
    {
        // TODO: handle error from h()
        //
        // The value of parameter `err` is the value thrown
        // in the throw statement (5, 6, or 7)
    }
}

[numthreads(16,1,1)]
void computeMain(uint3 tid : SV_DispatchThreadID)
{
    do
    {
        try errorHandlingFunction(tid.x);
    }
    catch
    {
        // Catch-all handlers are typically used when the
        // precise error information is not required
        //
        // TODO: handle error
    }
}

// Command (from this folder): timeout 60 slangc defer-catch-unreachable-handler.slang -target spirv -entry main -stage compute -o c.spv ; also slangi
// Expected: compiles (handler never entered). Observed: segmentation fault (139), also with SLANG_ASSERT=release-assert-only.
void main()
{
    int v1 = 0;
    defer
    {
        do
        {
        }
        catch (e : int)
        {
            v1 = (v1 != 0) ? 1 : 2;
        }
    }
}

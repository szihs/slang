// Command (from this folder): timeout 60 slangi hang-two-unmatched.slang   (also: slangc hang-two-unmatched.slang -target spirv -entry main -stage compute -o x.spv)
// Expected: 3 then 0 (g(1) throws EC, which neither inner clause matches, so it reaches main's catch; g(0) returns 0). Observed: never finishes (killed at 60 s).
[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
enum EB { B1 }
enum EC { C1 }
int fc(int x) throws EC { if (x > 0) throw EC.C1; return x; }
int g(int x) throws EC
{
    do
    {
        do
        {
            let r = try fc(x);
            return r;
        }
        catch (e : EA) { emit(1); }
    }
    catch (e : EB) { emit(2); }
    return 0;
}
void main()
{
    do { emit(try g(1)); } catch (e : EC) { emit(3); }
    do { emit(try g(0)); } catch (e : EC) { emit(4); }
}

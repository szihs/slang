[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
enum EB { B1 }
int fa(int x) throws EA { if (x > 0) throw EA.A1; return x; }
int g(int x) throws EB
{
    do { return try fa(x); }
    catch (e : EA) { emit(1); throw EB.B1; }
    catch (e : EB) { emit(2); return 20; }
}
export __extern_cpp int main()
{
    do { emit(try g(1)); } catch (e : EB) { emit(3); }
    return 0;
}

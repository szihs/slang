[noinline] void emit(int v) { printf("%d\n", v); }
enum EA { A1 }
enum EC { C1 }
int fc(int x) throws EC { if (x > 0) throw EC.C1; return x; }
int g(int x) throws EC
{
    do { let r = try fc(x); return r; }
    catch (e : EA) { emit(1); }
    return 0;
}
void main()
{
    do { emit(try g(1)); } catch (e : EC) { emit(3); }
    do { emit(try g(0)); } catch (e : EC) { emit(4); }
}

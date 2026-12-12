[noinline] void emit(int v) { printf("%d\n", v); }
void f() throws int { throw 1; }
int g() throws int
{
    do { try f(); }
    catch { emit(2); throw 5; }
    catch (e : int) { emit(e); return 20; }
    return 0;
}
void main()
{
    do { emit(try g()); } catch (e : int) { emit(3); }
}

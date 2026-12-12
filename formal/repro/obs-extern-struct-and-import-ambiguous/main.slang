[noinline] void emit(int v) { printf("%d\n", v); }
import common;
import lib;
extern struct Ext0 : I;
export __extern_cpp int main() { Ext0 e = Ext0(3); emit(e.get()); return 0; }

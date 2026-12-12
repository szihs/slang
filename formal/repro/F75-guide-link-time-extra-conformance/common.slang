public interface I { int f(); }
public interface J { int g(); }
public extern struct Ext : I;
public int useExt() { Ext e; return e.f(); }

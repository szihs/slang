public interface I { __init(int v); int get(); }
public struct A : I { int f; public __init(int v) { f = v; } public int get() { return f * 2; } }

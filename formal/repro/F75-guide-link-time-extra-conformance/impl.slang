import common;
public struct Bar : I, J { int f() { return 7; } int g() { return 8; } }
export struct Ext : I, J = Bar;

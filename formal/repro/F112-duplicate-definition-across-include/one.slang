// For comparison: the same two definitions in one file give E30201.
module one;
int f() { return 1; }
int f() { return 2; }
public int get() { return f(); }

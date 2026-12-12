// slangi cdefault.slang
// The same program as F118-private-nested-type/c.slang without "#language slang 2026".
// Observed: E30601 for v and E30600 at "N n;". Expected: the outer struct O can use N.
module cdefault;
public struct O { private struct N { int v; }; static int get() { N n; n.v = 3; return n.v; } }
void main() { printf("%d\n", O.get()); }

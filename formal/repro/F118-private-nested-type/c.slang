// In 2026 mode the private nested type is not usable even inside its own outer type (E30600 at "N n;"),
// because the private owner of N is taken to be N itself.
#language slang 2026
module c;
public struct O { private struct N { int v; }; static int get() { N n; n.v = 3; return n.v; } }
void main() { printf("%d\n", O.get()); }

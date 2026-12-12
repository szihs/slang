// using in the primary file reaches the included file h.slang.
module m;
__include h;
namespace N { int x() { return 7; } }
using N;
public int probe() { return g(); }

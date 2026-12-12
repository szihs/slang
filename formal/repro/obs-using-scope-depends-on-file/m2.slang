// using in the included file h2.slang does not reach the primary file: E30015 at x().
// An import in an included file, by contrast, applies to the whole module (repro r07).
module m2;
__include h2;
namespace N { int x() { return 7; } }
public int probe() { return x(); }

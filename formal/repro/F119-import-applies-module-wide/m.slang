// Spec declarations.md:26: an import applies only to the source unit that contains it.
// Expected: e.slang cannot see f (E30015). Observed: prints 4.
module m;
__include e;
import lib;
void main() { printf("%d\n", g()); }

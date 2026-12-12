// Expected: 106 (spec declarations.md:49-58: code that imports mc sees what mc re-exports).
// Observed: E30015 undefined identifier x.
import mc;
void main() { printf("%d\n", x()); }

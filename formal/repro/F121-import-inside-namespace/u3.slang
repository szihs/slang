// Guide 04:99 places import at global scope; import inside a function or struct gives E30102.
// Observed: import inside a namespace is accepted and the import is visible outside the namespace too (prints 1, 1).
namespace N { import lib; int g() { return lv(); } }
void main() { printf("%d\n", N.g()); printf("%d\n", lv()); }

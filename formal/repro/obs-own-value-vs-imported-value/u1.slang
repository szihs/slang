// The module own function wins over the imported one: prints 3.
import a;
int f() { return 3; }
void main() { printf("%d\n", f()); }

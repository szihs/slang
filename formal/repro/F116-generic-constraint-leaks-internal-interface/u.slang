// Observed: another module calls gen through the internal interface and prints 9.
import lib;
void main() { Impl i; printf("%d\n", gen(i)); }

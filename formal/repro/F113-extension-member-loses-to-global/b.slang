// Control: the same member declared in the struct body wins. Prints 107.
struct S0 { static int site() { return x(); } static int x() { return 107; } };
int x() { return 106; }
void main() { printf("%d\n", S0.site()); }

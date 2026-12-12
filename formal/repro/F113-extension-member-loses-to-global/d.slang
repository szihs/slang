// Same with instance methods: prints 106.
struct S0 { int site() { return x(); } };
extension S0 { int x() { return 107; } }
int x() { return 106; }
void main() { S0 s; printf("%d\n", s.site()); }

struct S0 { static int site() { return x(); } };
extension S0 { static int x() { return 107; } }
int x() { return 106; }
export __extern_cpp int main() { printf("%d\n", S0.site()); return 0; }

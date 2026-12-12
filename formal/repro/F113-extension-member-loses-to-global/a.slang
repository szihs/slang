// Inside a method of S0, x() should call the member S0.x (inner scope first, the compiler's own
// comment at slang-check-overload.cpp:2381-2388). Expected: 107. Observed: 106 (the global x).
struct S0 { static int site() { return x(); } };
extension S0 { static int x() { return 107; } }
int x() { return 106; }
void main() { printf("%d\n", S0.site()); }

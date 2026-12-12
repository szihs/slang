[noinline] public void emit(int v) { printf("%d\n", v); }
extern int f(int x);
export __extern_cpp int main() { emit(f(4)); return 0; }

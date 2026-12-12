// guide :336: "There are no built-in types conforming to this interface" (IDifferentiablePtrType).
// diff.meta.slang:1386 and :1417 declare conditional conformances for arrays and Optional.
struct P : IDifferentiablePtrType { typealias Differential = P; int idx; };
void need<T : IDifferentiablePtrType>(T t) {}
export __extern_cpp int main() { P a[2] = { { 1 }, { 2 } }; need(a); Optional<P> o = a[0]; need(o); printf("ok\n"); return 0; }

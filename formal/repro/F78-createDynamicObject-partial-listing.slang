// createDynamicObject for a type that is left out of the -conformance list dispatches to another type.
// Run:      slangc F78-createDynamicObject-partial-listing.slang -target exe -o x -conformance "T:IP=0" && ./x
//           (DYLD_LIBRARY_PATH or LD_LIBRARY_PATH must name the build's lib directory)
// Observed: 4321 5     (the second object is a Z with z = 5; Z.sum() is 15)
//           with -conformance "T:IP=0" -conformance "Z:IP=1": 4321 15 (correct)
//           with only -conformance "Z:IP=1": 3 15;  with no -conformance: error E50100
// Expected: a diagnostic, since createDynamicObject<IP, Z> names Z. include/slang.h:4799-4813 says an
//           excluded type gets nothing in the dispatch logic, and that with no conformances listed all
//           implementations are included, which E50100 contradicts.
// Public issue #14698 (open) describes the mechanism: explicit and automatic ids collide.
[noinline] void emit(int v) { printf("%d\n", v); }
struct Inner { int x; int y; }
interface IP { int sum(); }
struct T : IP { int a; int b; int c; int d; int sum() { return a + b + c + d; } }
struct Z : IP { int z; int sum() { return z * 3; } }
T makeT() { T r; r.a = 1; r.b = 20; r.c = 300; r.d = 4000; return r; }
Z makeZ() { Z r; r.z = 5; return r; }
int callSum(IP p) { return p.sum(); }
IP pick(int i) { if (i == 0) return makeT(); return makeZ(); }
export __extern_cpp int main() { for (int i = 0; i < 2; i++) { IP p; if (i == 0) p = createDynamicObject<IP, T>(0, makeT()); else p = createDynamicObject<IP, Z>(1, makeZ()); emit(p.sum()); } return 0; }

// The same initializer-list element means different things depending on how many elements follow it.
// Run:      slangi F99-initializer-list-meaning-depends-on-length.slang
// Observed: 1 1 1 | 1 2 0 | 1 1 1 2 | 1 2 3 4 | 1 2 3 0 | 1 0 | 1 2 0 0   (bars added here)
//           int3 a = {1}          is (1,1,1): the scalar is spread over the vector;
//           int3 b = {1, 2}       is (1,2,0): the missing element is zero;
//           SV s = {1, 2}         is v=(1,1,1), k=2: one element per member, the first one spread;
//           SV t = {1, 2, 3, 4}   is v=(1,2,3), k=4: the vector takes three elements;
//           SV u = {1, 2, 3}      is v=(1,2,3), k=0.
//           Every target that runs the program agrees; same on the Linux release build and the July build.
// Source:   _coerceInitializerList (source/slang/semantic-checking/slang-check-conversion.cpp) tries
//           the constructor reading first and falls back to the member-by-member reading when that fails.
// Documents: docs/user-guide/02-conventional-features.md:1162 says a list is "equivalent to calling
//           the struct's constructor"; :1239 describes flattening for arrays of structs only; the
//           spec (types-struct.md:225-226) gives one value per member. Neither describes the switch.
[noinline] void emit(int v) { printf("%d\n", v); }
struct SV { int3 v; int k; };
struct SA { int a[3]; int k; };
void main()
{
    int3 a = {1};        emit(a.x); emit(a.y); emit(a.z);
    int3 b = {1, 2};     emit(b.x); emit(b.y); emit(b.z);
    SV s = {1, 2};       emit(s.v.x); emit(s.v.y); emit(s.v.z); emit(s.k);
    SV t = {1, 2, 3, 4}; emit(t.v.x); emit(t.v.y); emit(t.v.z); emit(t.k);
    SV u = {1, 2, 3};    emit(u.v.x); emit(u.v.y); emit(u.v.z); emit(u.k);
    int3 c[2] = {{1}, {2, 3}}; emit(c[0].y); emit(c[1].z);
    SA w = {1, 2};       emit(w.a[0]); emit(w.a[1]); emit(w.a[2]); emit(w.k);
}

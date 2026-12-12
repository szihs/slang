// Expected: 1 then 2 (two different modules, each with its own internal helper).
// Observed: 1 then 1.
import lib1.utils;
import lib2.utils;
void main() { printf("%d\n", a()); printf("%d\n", b()); }

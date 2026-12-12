// Expected: E30201 redefinition of f (as for one.slang).
// Observed: accepted; prints 1 then 1.
import m2;
void main() { printf("%d\n", fromM2()); printf("%d\n", fromH2()); }

// guide :463: bwd_diff applied to f directly outside module A
import A;
void main() { var p = diffPair(3.0); bwd_diff(f)(p, 1.0); printf("%f\n", p.d); }

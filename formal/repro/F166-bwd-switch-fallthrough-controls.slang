// Finding 166: the defect function without bwd_diff, with fwd_diff, and a bwd_diff control without fall-through.
// Run:      slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include && ./x.exe   (slangi stops on this file
//           with "unimplemented: VM bytecode gen for inst", a different limitation)
// Expected and observed: "f 6.000000", "fwd 5.000000", "bwd, no fall-through 5.000000".
[Differentiable]
float f(float x, int n) {
  float r = x;
  switch (n) {
  case 0: r = r * x;
  case 1: r = r + x; break;
  }
  return r;
}
[Differentiable]
float g(float x, int n) {
  float r = x;
  switch (n) {
  case 0: r = r * x; r = r + x; break;
  case 1: r = r + x; break;
  }
  return r;
}
export __extern_cpp int main()
{
    printf("f %f\n", f(2.0, 0));
    printf("fwd %f\n", fwd_diff(f)(diffPair(2.0, 1.0), 0).d);
    var p = diffPair(2.0); bwd_diff(g)(p, 0, 1.0); printf("bwd, no fall-through %f\n", p.d);
    return 0;
}

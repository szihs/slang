// F74 control: a `static const` requirement of type float is rejected, and the message says "int or bool".
// Run:      slangc F74-static-const-float-requirement.slang -target exe -o x
// Observed: error E30306   (dc29aa6389, Mac debug)
interface I { static const float a; }
struct S : I { static const float a = 1.5; }
export __extern_cpp int main() { printf("%d\n", int(S.a)); return 0; }

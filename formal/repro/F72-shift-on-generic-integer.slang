// << and >> are not available on a type parameter constrained by IInteger or ILogical.
// Run:      slangc F72-shift-on-generic-integer.slang -target hlsl -entry computeMain -stage compute
// Observed: error E39999: no overload for '<<' applicable to arguments of type (T, int)
//           error E39999: no overload for '>>' applicable to arguments of type (T, int)
// ILogical requires shl and shr (source/slang/core.meta.slang:214-222), and generic &, | and ^
// exist, but there is no generic operator<< or operator>>. The spec lists
// `T operator << (T lhs, int amount)` for these types (expressions-operators.md:91-92) and the
// user guide says operator overloads are defined for the interfaces (06-interfaces-generics.md:1412).
// Public issue: shader-slang/slang#14401 (open).
T shl1<T : IInteger>(T v) { return v << 1; }
T shr1<T : ILogical>(T v) { return v >> 1; }
T and1<T : IInteger>(T v) { return v & T(1); }
RWStructuredBuffer<int> o;
[numthreads(1, 1, 1)]
void computeMain() { o[0] = shl1(3) + shr1(8) + and1(5); }

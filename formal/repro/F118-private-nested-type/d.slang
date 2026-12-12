// Guide 04:203: a member cannot be more visible than its parent. Expected E30601 for x, f and Inner.
// Observed: E30601 for x and f only; the nested public struct is accepted.
module d;
internal struct S { public int x; public int f() { return 1; } public struct Inner { int y; }; }

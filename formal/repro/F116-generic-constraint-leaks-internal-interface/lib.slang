// Guide 04:202: a public function may not mention a less visible type in its signature.
// Expected: E30604 on gen (as for return/parameter types). Observed: accepted.
module lib;
internal interface IH { int m(); }
public int gen<T : IH>(T t) { return t.m(); }
public struct Impl : IH { public int m() { return 9; } }

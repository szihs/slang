// Guide 04:204 says the member satisfying a requirement must be at least min(struct, requirement) = public: expected E30xxx.
// Observed: accepted.
module a;
public interface I { int m(); }
public struct S : I { internal int m() { return 1; } }

// Spec types-interface.md:91-92 says the member may not be more visible than the requirement: expected an error.
// Observed: accepted. (The guide rule accepts this one.)
module b;
internal interface I { int m(); }
public struct S : I { public int m() { return 1; } }

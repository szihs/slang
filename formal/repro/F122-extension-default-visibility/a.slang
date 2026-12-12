// Neither document says what visibility an extension has. Observed: an unmodified extension is internal,
// so its public member gets E30601; "public extension" is needed.
module a;
public struct S { public int v; }
extension S { public int f() { return 1; } }

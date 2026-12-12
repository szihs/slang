// slangc pa.slang -o pa.slang-module
// Control: with "public extension" the public member is accepted.
module pa;
public struct S { public int v; }
public extension S { public int f() { return 1; } }

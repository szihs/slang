// slangc libp.slang -o libp.slang-module
// Control: the same internal interface as a parameter type gives E30604.
module libp;
internal interface IH { int m(); }
public int use(IH h) { return h.m(); }

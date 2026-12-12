// slangc toplevel.slang -o toplevel.slang-module
// Control: a private struct at the top level gives E30603.
module toplevel;
private struct P { int v; };

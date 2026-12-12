// Guide 04:63 shows `implementing "m.slang"; // alternate syntax.`
// Observed: warning E30506 "file extension in module name" for c.slang.
module m;
__include c;
public int fm() { return fc(); }

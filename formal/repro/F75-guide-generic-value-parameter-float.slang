// F75 (5), control: a generic value parameter of type float is rejected.
// Run:      slangc F75-guide-generic-value-parameter-float.slang
// Observed: error E30624   (dc29aa6389, Mac debug)
float e<let n : float>() { return n; }

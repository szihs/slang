// The user guide reads `|` in a capability definition as "or". The compiler merges alternatives
// that share a target and a stage.
// Run:      slangc F18-sm66-or-reading.slang -target hlsl -entry computeMain -stage compute -profile sm_6_5 -o x.hlsl
// Observed: warning E41012 names 'sm_6_6'.
// The real definition is `alias sm_6_6 = sm_6_6_version | GL_EXT_shader_atomic_int64 + ... | sm_6_5;`
// Read as "or", the alternative `sm_6_5` is sufficient and no diagnostic is expected.
// Read as the capdef header says (a union on one target), shader model 6.6 is necessary.
// Compiler at dc29aa6389. Not a regression test yet.

[require(sm_6_6)]
void needsSm66() {}

[shader("compute")]
[numthreads(1, 1, 1)]
void computeMain()
{
    needsSm66();
}

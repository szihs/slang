// Two [require] attributes on the same target act as "and"; the user guide says "or".
// Run:      slangc F16-two-requires-same-target.slang -target hlsl -entry computeMain -stage compute -capability hlsl_nvapi -o x.hlsl
// Observed: Either capability alone gives E41012 for the other; both together compile clean.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

// The user guide (05-capabilities.md, "Capability Atoms and Capability
// Requirements") says that several [require] attributes form a disjunction.
// Both alternatives below are for the HLSL target and no particular stage.
[require(hlsl, hlsl_nvapi)]
[require(hlsl, ser_hlsl_native)]
void either() {}

[shader("compute")]
[numthreads(1,1,1)]
void computeMain()
{
    either();
}

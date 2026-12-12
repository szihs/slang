// `ser` on HLSL is stored as needing NVAPI and native DXR together.
// Run:      slangc F15-ser-hlsl-two-paths.slang -target hlsl -entry rayGenerationMain -stage raygeneration -profile sm_6_9 -capability ser_dxr -o x.hlsl
// Observed: warning E41012 names 'hlsl_nvapi'. With -profile sm_6_5 -capability hlsl_nvapi it names 'ser_hlsl_native'.
// Expected: no diagnostic. `ser` is defined as `... | ser_nvapi | ser_dxr | cuda`.
// Compiler at dc29aa6389. Not a regression test yet.

// `needsSer` asks for `ser`. In slang-capabilities.capdef, `ser` is a list of alternatives
// and one of them is `ser_dxr` (native DXR 1.3, shader model 6.9).
[require(ser)]
void needsSer() {}

[shader("raygeneration")]
void rayGenerationMain()
{
    needsSer();
}

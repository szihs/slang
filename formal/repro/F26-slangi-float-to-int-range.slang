// slangi: out-of-range float to int depends on the host CPU.
// Run:      slangi F26-slangi-float-to-int-range.slang
// Observed: arm64: 2147483647 0 -2147483648 0. x86-64: -2147483648 1294967296 -2147483648 -2147483648.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

float runtimeF(float value)
{
    float result = 0;
    for (int i = 0; i < 2; i++)
        result = (i == 0) ? value : result;
    return result;
}
void main()
{
    float big = runtimeF(3e9);
    float nan = runtimeF(0.0) / runtimeF(0.0);
    printf("%d %u %d %d\n", int(big), uint(-big), int(-big), int(nan));
}

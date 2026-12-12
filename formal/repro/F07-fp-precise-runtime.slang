// Float rewrites under -fp-mode precise change results at run time.
// Run:      slangc F07-fp-precise-runtime.slang -target exe -fp-mode precise -o f7run && ./f7run
// Expected: 0.000000, 0.000000, nan (IEEE 754). Observed on dc29aa6389: -0.000000, -0.000000, 0.000000.

static const float X[3] = { -0.0f, 1.0f, 0.0f };
export __extern_cpp int main()
{
    for (int i = 0; i < 1; i++)
    {
        float x = X[i];                  // -0.0
        float inf = X[i + 1] / X[i + 2]; // 1.0 / 0.0 = +inf
        printf("x + 0.0f    = %f\n", x + 0.0f);
        printf("x - (-0.0f) = %f\n", x - (-0.0f));
        printf("inf - inf   = %f\n", inf - inf);
        printf("x * 0.0f    = %f\n", x * 0.0f);
    }
    return 0;
}

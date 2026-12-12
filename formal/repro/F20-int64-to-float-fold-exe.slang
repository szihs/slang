// int64_t to float: the folded result and the run-time result differ.
// Run:      slangc F20-int64-to-float-fold-exe.slang -target exe -o f20 && ./f20
// Expected: two equal lines, 1152921642045800448.000000. Observed on dc29aa6389: folded 1152921504606846976.000000.

static const int64_t V[1] = { 0x1000001000000001ll };   // 2^60 + 2^36 + 1
export __extern_cpp int main()
{
    int64_t z = 0x1000001000000001ll;
    printf("folded:   %f\n", float(z));
    for (int i = 0; i < 1; i++)
        printf("run time: %f\n", float(V[i]));
    return 0;
}

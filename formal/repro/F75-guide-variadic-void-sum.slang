// F75 (3): the variadic `sum` example of user guide chapter 6 ("Variadic Generics"), unchanged.
// Run:      slangc F75-guide-variadic-void-sum.slang
// Observed: error E30019 twice   (dc29aa6389, Mac debug). The function is `void` but returns `result`.
void accumulateHelper(inout int dest, int value) { dest += value; }

void sum<each T>(expand each T args) where T == int
{
    int result = 0;
    expand accumulateHelper(result, each args);
    return result;
}

void test()
{
    int x = sum(1,2,3); // x == 6
}

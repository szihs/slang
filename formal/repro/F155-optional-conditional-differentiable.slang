// Run: slangi F155-optional-conditional-differentiable.slang   Prints "ok": Optional<float> and Conditional<float, true> conform to IDifferentiable.
void need<T : IDifferentiable>(T t) {}
void main()
{
    Optional<float> o = 1.0;
    need(o);
    Conditional<float, true> c = Conditional<float, true>(2.0);
    need(c);
    printf("ok\n");
}

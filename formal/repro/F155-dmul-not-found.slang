// Run: slangi F155-dmul-not-found.slang   The design note names dmul as a method of IDifferentiable. Observed: E30027.
void main()
{
    float d = float.dmul(2.0, 3.0);
    printf("%f\n", d);
}

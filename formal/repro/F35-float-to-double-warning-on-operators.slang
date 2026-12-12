// Warning E30082 (implicit float-to-double) fires on operator operands.
// Run:      slangc F35-float-to-double-warning-on-operators.slang -target spirv-asm -stage compute -entry main -o x.spvasm
// Observed: E30082 on `f` in `h(f)` and on `f` in `f + 1.0lf`; none on `double r = f;`.
// Spec:     expressions-conversions.md:282 says "warning, function-call arguments only";
//           the remark at :305-312 lists operator calls as a separate context.
// Source:   slang-check-expr.cpp:4893 and :4900 coerce operands with CoercionSite::Argument.
//           The comment at :4885-4888 says these coercions emit no not-recommended warning,
//           yet `int + half` and `bool + float` emit E30081.
// Compiler at 986e2f3d82 (Mac debug) and ea72807df1 (Linux release): same result. Not a regression test yet.

void h(double d) {}
void t3(float f, int i, half hf, bool b)
{
    double r = f;
    h(f);
    double q = f + 1.0lf;
    half s = i + hf;
    float u = b + f;
}
void main() {}

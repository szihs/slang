// Run: slangc <file> -target exe -o x.exe -Xgenericcpp -I<repo>/include && ./x.exe
// (slangi can not run it: "VM bytecode gen for inst".)
// f(a, b) at a = -2 < 0 is (b, b, 0). Expected: seed (1,0,0) -> a.d 0, b.d 1; seed (0,1,0) -> a.d 0, b.d 1.
// Observed on exe, cpu, llvm, Metal: forward 1 1 (correct); backward b.d = 2 then 0. targets=vk gives 0 1 0 1 (correct).
// The IR after finalizeAutoDiffPass and just before eliminatePhis is correct; after eliminatePhis the
// updateElement for one phi argument is written into the register of the other phi parameter.
[Differentiable]
float3 f(float a, float b)
{
    float3 p = float3(a, b, 0.0);
    float3 w = float3(0.0, 0.0, 0.0);
    w.x = p.x;
    w.y = p.y;
    if (w.x < 0.0)
        p.x = w.y;
    return p;
}
[noinline] void emit(float v) { printf("%f\n", v); }
export __extern_cpp int main()
{
    // a = -2 < 0, so f = (b, b, 0). d f.x / d b = 1, d f.y / d b = 1, d f.x / d a = 0.
    let r = fwd_diff(f)(diffPair(-2.0, 0.0), diffPair(5.0, 1.0));
    emit(r.d.x); emit(r.d.y);
    var a = diffPair(-2.0); var b = diffPair(5.0);
    bwd_diff(f)(a, b, float3(1.0, 0.0, 0.0));
    emit(a.d); emit(b.d);
    var a2 = diffPair(-2.0); var b2 = diffPair(5.0);
    bwd_diff(f)(a2, b2, float3(0.0, 1.0, 0.0));
    emit(a2.d); emit(b2.d);
    return 0;
}

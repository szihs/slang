// guide :603-621 closer to as written: obj.foo(x) with x a float, BaseType abstract.
interface IFoo : IDifferentiable
{
    associatedtype BaseType : IDifferentiable;
    [Differentiable]
    BaseType foo(BaseType x);
};
struct Impl : IFoo
{
    typealias BaseType = float;
    float k;
    [Differentiable]
    float foo(float x) { return k * x * x; }
};
IFoo makeObj(float k) { Impl i; i.k = k; return i; }
[Differentiable]
float calc(float x)
{
    IFoo obj = makeObj(2.0);
    return obj.foo(x);
}

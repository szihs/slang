// F75 (1): the ArrayFloatContainer example of user guide chapter 6 ("Associated Types"), unchanged.
// Run:      slangc F75-guide-getCount-returns-iterator.slang
// Observed: error E38106 and error E30019   (dc29aa6389, Mac debug)
// Control:  with `uint getCount() { return 10; }` the file compiles.
interface IIterator
{
    This next();
}
interface IFloatContainer
{
    associatedtype Iterator : IIterator;
    uint getCount();
    Iterator begin();
    Iterator end();
    float getElementAt(Iterator iter);
};
struct ArrayIterator : IIterator
{
    uint index;
    __init(int x) { index = x; }
    ArrayIterator next()
    {
        return ArrayIterator(index + 1);
    }
}
struct ArrayFloatContainer : IFloatContainer
{
    float content[10];
    typedef ArrayIterator Iterator;
    Iterator getCount() { return 10; }
    Iterator begin() { return ArrayIterator(0); }
    Iterator end() { return ArrayIterator(10); }
    float getElementAt(Iterator iter) { return content[iter.index]; }
}

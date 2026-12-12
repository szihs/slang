// F75 (2): the generic `sum` example of user guide chapter 6, with the interfaces the guide gives.
// Run:      slangc F75-guide-iterator-not-equal.slang
// Observed: error E39999 no overload for '!=' applicable to arguments of type (T.Iterator, T.Iterator)
//           (dc29aa6389, Mac debug). IIterator declares only next().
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
float sum<T:IFloatContainer>(T container)
{
    float result = 0.0f;
    for (T.Iterator iter = container.begin(); iter != container.end(); iter=iter.next())
    {
        float val = container.getElementAt(iter);
        result += val;
    }
    return result;
}

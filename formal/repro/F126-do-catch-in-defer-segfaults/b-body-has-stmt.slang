void main()
{
    int v1 = 0;
    defer
    {
        do { v1 = 1; } catch (e : int) { v1 = 2; }
    }
}

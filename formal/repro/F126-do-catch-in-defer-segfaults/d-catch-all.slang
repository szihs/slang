void main()
{
    int v1 = 0;
    defer
    {
        do { } catch { v1 = 2; }
    }
}

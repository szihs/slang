// opt_structured_buffer
// documents: spec/types-optional.md:140-144
// expectation: reject

StructuredBuffer<Optional<int>> b;
RWStructuredBuffer<int> o;
[numthreads(1,1,1)]
void main() { o[0] = b[0].hasValue ? 1 : 0; }

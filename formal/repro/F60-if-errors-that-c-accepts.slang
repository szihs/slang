// Three #if lines that C accepts and Slang rejects. Each block prints the branch that was taken.
// Run:      slangc -E F60-if-errors-that-c-accepts.slang     (compare: clang -E -P -x c)
// Observed (dc29aa6389): errors E15103 (line 5), E15201 and E15103 (line 10), E15202 (line 15);
//           output `A T B F C F`. clang prints A T, B T, C F and no diagnostic.
#if 1 ? 1 : 0
A T
#else
A F
#endif
#if +1
B T
#else
B F
#endif
#if 0 && (1/0)
C T
#else
C F
#endif

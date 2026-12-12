// The name of a function-like macro in #if, with no argument list, makes the directive read on
// into the next line, which is then lost.
// Run:      slangc -E F58-function-like-macro-name-in-if.slang
// Observed: warning E15205 (undefined identifier F), error E15103 pointing at `z`, output `after`
// clang -E -P -x c prints `z` and `after`.
// Source: slang-preprocessor.cpp:1777-1778 skips all whitespace, line breaks included, before
// looking for the opening parenthesis.
#define F(x) x
#if !F
z
#endif
after

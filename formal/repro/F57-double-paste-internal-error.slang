// Two paste operators in a row abort the compiler.
// Run:      slangc -E F57-double-paste-internal-error.slang
// Observed: error[E99997]: Slang compilation aborted due to an exception of InternalError
//           unexpected: token paste op in macro expansion          (986e2f3d82, ea72807df1)
// clang -E -P -x c reports an ordinary error: pasting formed an invalid preprocessing token.
// Source: slang-preprocessor.cpp:2609 SLANG_UNEXPECTED; the comment at 2595 says consecutive
// paste operators should be treated as one.
#define B(x) x ## ## x
B(1)

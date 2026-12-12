// In #if, ^ binds looser than |. C has & above ^ above |.
// Run:      slangc -E F59-if-xor-binds-looser-than-or.slang
// Observed: ELSEBRANCH      (986e2f3d82, ea72807df1)
// clang -E -P -x c prints IFBRANCH: 1 | (1 ^ 1) is 1; (1 | 1) ^ 1 is 0.
// The same expression in code gives 1.
// Source: slang-preprocessor.cpp:3174-3179 gives | precedence 4 and ^ precedence 3.
#if 1 | 1 ^ 1
IFBRANCH
#else
ELSEBRANCH
#endif

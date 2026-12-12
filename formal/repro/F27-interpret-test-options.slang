// INTERPRET test options are not passed to the compiler.
// Run:      slangi F27-interpret-test-options.slang -warnings-as-errors all   (what slang-test runs)
// Observed: Prints "ran", exit 0. slangc with the same option stops with E31200.
// Compiler at 986e2f3d82 unless the line says otherwise. Not a regression test yet.

//TEST:INTERPRET(filecheck=CHECK): -warnings-as-errors all
// slang-test runs: slangi warn_as_error.slang -warnings-as-errors all
[deprecated("use h")]
void g() {}
void main()
{
    g();
    //CHECK: ran
    printf("ran\n");
}

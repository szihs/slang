// F101, second form: a `let` variable without an initial value can never get a value.
// Run:      slangi F101-let-assign-later-rejected.slang
// Observed: error E30011 at `x = 3`. The declaration `let x : int;` itself gets no diagnostic.
[noinline] void emit(int v) { printf("%d\n", v); }
void main() { let x : int; x = 3; emit(x); }

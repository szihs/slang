// catch_after_catch_all
// documents: spec/statements-do-catch.md:32-33
// expectation: open

void f() throws int { throw 1; }
void main() { do { try f(); } catch { } catch (e : int) { } }

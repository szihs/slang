// Guide 04:246-249: a module is legacy unless it *begins* with a module declaration (or uses __include or visibility modifiers).
// This file does not begin with one, so the guide makes lm public. Observed: E30600 at the use.
int lm() { return 4; }
module latemod;

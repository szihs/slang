// No module declaration, no __include, no visibility modifier: legacy by the guide, so v25 is public.
// Observed: the explicit #language line makes it non-legacy and v25 internal (E30600).
#language slang 2025
int v25() { return 7; }

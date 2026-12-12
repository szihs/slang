// Guide 04:205: "type definitions themselves cannot be private". Top-level private struct gets E30603,
// but a nested one is accepted, and its unmodified member then gets E30601.
module a;
public struct O { private struct N { int v; }; }

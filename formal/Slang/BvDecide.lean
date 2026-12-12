/-
`bv_decide` runs an external SAT solver with a wall-clock limit of 10 seconds. On a
machine under load, or on a small CI runner, a correct proof then fails with "The SAT
solver timed out". `bv_decide_long` is the same tactic with a limit that the load does
not reach in practice. The limit has no effect on what is proved: Lean checks the
certificate of the solver in the same way for each limit.
-/
import Std.Tactic.BVDecide

/-- `bv_decide` with a wall-clock limit of 600 seconds for the SAT solver. -/
macro "bv_decide_long" : tactic => `(tactic| bv_decide (timeout := 600))

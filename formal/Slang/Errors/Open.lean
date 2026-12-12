/-
What the direct meaning does in cases the documents leave open or that the compiler
handles differently.

* `defer_throw_stuck`: a deferred statement that is left by an uncaught error makes the
  enclosing scope stuck (the model's "rejected or undefined"), whichever normal way the
  scope itself was left. `statements-throw.md` forbids a `throw` that escapes a deferred
  statement; the model has no meaning for it.
* `loop_continue_runs_defers`: in `while (c) { defer emit(k1); ...; defer emit(kn); s }`,
  an iteration that leaves by `continue` prints what `s` printed, then `kn, ..., k1` once
  each, and only then starts the next test of `c`.
* `clause_throw_leaves`: an error thrown inside a clause body leaves the whole
  `do`/`catch`, whatever the later clauses are (`statements-throw.md`: the error handling
  stack holds the `do` bodies of the enclosing statements, and a clause body is not in a
  `do` body of its own statement).
-/
import Slang.Errors.Defer

namespace Slang.Errors

/-- **Throw escaping a deferred statement.** If a scope leaves normally (or by `break`,
`continue` or `return`) with one deferred statement `d` scheduled, and `d` is left by an
error, the scope is stuck. -/
theorem defer_throw_stuck (ac : Bool) (fns : List Fn) (m : Nat) (env env1 env2 : Env)
    (s d : Stmt) (o : D.Out) (t t2 : List Int) (e : Err) (p : List Stmt)
    (h : D.execS ac fns (m + 1) env s = (o, env1, t, [d]))
    (ho : o = .norm ∨ o = .brk ∨ o = .cont ∨ ∃ v, o = .ret v)
    (hd : D.scope ac fns m env1 d = (.thrw e p, env2, t2)) :
    D.scope ac fns (m + 2) env s = (.stuck, env1, t) := by
  have hr : D.runDs ac fns (m + 1) env1 [d] = none := by
    simp [D.runDs, hd]
  rcases ho with rfl | rfl | rfl | ⟨v, rfl⟩ <;> simp [D.scope, h, hr]

/-- **`continue` in a loop with deferred statements.** One iteration that leaves its body
by `continue` prints the body's output, then the deferred markers in reverse order, and the
loop then goes on from the environment the body left. -/
theorem loop_continue_runs_defers (ac : Bool) (fns : List Fn) (ks : List Int) (s : Stmt)
    (c : Expr) (n : Nat) (hn : 3 ≤ n) (env env1 : Env) (t : List Int) (k : Int)
    (hc : D.evalE ac fns (n + ks.length + 1) env c = (.val (.int k), []))
    (hk : truthy k = true)
    (hs : D.execS ac fns n env s = (.cont, env1, t, [])) :
    D.execS ac fns (n + ks.length + 2) env (.while c (defers ks s)) =
      match D.execS ac fns (n + ks.length + 1) env1 (.while c (defers ks s)) with
      | (o2, env2, t2, _) => (o2, env2, t ++ ks.reverse ++ t2, []) := by
  have hb := defer_lifo ac fns ks s n hn env env1 .cont t hs (Or.inr (Or.inr (Or.inl rfl)))
  simp only at hb
  simp only [D.execS, hc, D.stmtI, D.stmtE, hk, ↓reduceIte, hb, List.nil_append]

/-- **A throw from a clause body leaves the `do`/`catch`.** If the body throws an error of
type `ty`, the first clause catches it, and the clause body throws `e2`, the statement is
left with `e2`, for every list `rest` of later clauses (even one that would catch `e2`). -/
theorem clause_throw_leaves (ac : Bool) (fns : List Fn) (n : Nat) (env env1 env3 : Env)
    (body h : Stmt) (ty x : Nat) (rest : Handlers) (v : Int) (pend pend2 : List Stmt)
    (t t2 : List Int) (e2 : Err)
    (hb : D.scope ac fns n env body = (.thrw ⟨ty, v⟩ pend, env1, t))
    (hh : D.scope ac fns n (env1.set x (.int v)) h = (.thrw e2 pend2, env3, t2)) :
    D.execS ac fns (n + 1) env (.doCatch body (.cons (some ty) x h rest)) =
      (.thrw e2 (pend2 ++ pend), env3, t ++ t2, []) := by
  simp only [D.execS, hb, Handlers.findIdx, clauseMatches, beq_self_eq_true, ↓reduceIte,
    Handlers.get, Option.isSome_some, hh]

end Slang.Errors

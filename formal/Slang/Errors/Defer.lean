/-
Properties of `defer` in the direct meaning, and of the handler search of the compiler.

* `defer_lifo`: a scope `{ defer emit(k1); ...; defer emit(kn); s }` prints what `s` prints and
  then `kn, ..., k1`, exactly once each, whichever way `s` leaves the scope (falls off the
  end, `break`, `continue`, `return`, and an error when deferred statements run at the
  scope's exit), and it leaves the way `s` left.
* `defer_pending_after_catch`: with `ac = true` an error leaves the scope without running the
  deferred statements; they are pending, in reverse order.
* `catch_order_after_catch` / `catch_order_unwind`: a `do`/`catch` whose body is such a scope
  and whose clause catches the error prints the handler's output before the deferred markers
  with `ac = true` (the order `statements-defer.md` gives) and after them with `ac = false`
  (the order of the lowering in `Model.lean`, which `simulation` relates to the compiler).
* `findBuggy_never_returns`: the loop of `findErrorHandler` as written in
  `slang-lower-to-ir.cpp:874-875` (`handler = context->catchHandler->prev`) never returns
  when the two innermost handlers do not match; `findFixed_eq` shows that stepping with
  `handler->prev` gives the first matching handler.
-/
import Slang.Errors.Model

namespace Slang.Errors

/-- `{ defer emit(k1); ...; defer emit(kn); s }` without the braces. -/
def defers : List Int → Stmt → Stmt
  | [], s => s
  | k :: ks, s => .seq (.defer (.emit (.lit k))) (defers ks s)

theorem runDs_nil_any (ac : Bool) (fns : List Fn) (n : Nat) (env : Env) :
    D.runDs ac fns n env [] = some (env, []) := by
  cases n <;> simp [D.runDs]

def markers (ks : List Int) : List Stmt := ks.map fun k => .emit (.lit k)

theorem execS_defers (ac : Bool) (fns : List Fn) (s : Stmt) (env : Env) :
    ∀ (ks : List Int) (n : Nat), 1 ≤ n →
      D.execS ac fns (n + ks.length) env (defers ks s) =
        let r := D.execS ac fns n env s
        if r.1 matches .norm then (r.1, r.2.1, r.2.2.1, markers ks ++ r.2.2.2)
        else (r.1, r.2.1, r.2.2.1, markers ks ++ r.2.2.2)
  | [], n, _ => by simp [defers, markers]
  | k :: ks, n, hn => by
    have h1 : n + (k :: ks).length = (n + ks.length - 1 + 1) + 1 := by simp; omega
    rw [h1]
    simp only [defers, D.execS]
    have h2 : n + ks.length - 1 + 1 = n + ks.length := by omega
    rw [h2, execS_defers ac fns s env ks n hn]
    rcases D.execS ac fns n env s with ⟨o, env1, t, ds⟩
    cases o <;> simp [markers]

/-- The statements a scope schedules, from `execS_defers` in a simpler form. -/
theorem execS_defers' (ac : Bool) (fns : List Fn) (s : Stmt) (env : Env) (ks : List Int)
    (n : Nat) (hn : 1 ≤ n) (o : D.Out) (env1 : Env) (t : List Int) (ds : List Stmt)
    (h : D.execS ac fns n env s = (o, env1, t, ds)) :
    D.execS ac fns (n + ks.length) env (defers ks s) = (o, env1, t, markers ks ++ ds) := by
  rw [execS_defers ac fns s env ks n hn, h]
  cases o <;> rfl

theorem runDs_markers (ac : Bool) (fns : List Fn) (env : Env) :
    ∀ (ks : List Int) (r : Nat), D.runDs ac fns (r + ks.length + 3) env (markers ks) = some (env, ks)
  | [], r => by simp [markers, D.runDs]
  | k :: ks, r => by
    have h1 : r + (k :: ks).length + 3 = (r + ks.length + 2 + 1) + 1 := by simp; omega
    rw [h1]
    simp only [markers, List.map_cons, D.runDs, D.scope, D.execS, D.evalE, D.stmtI, D.stmtE]
    have h2 : r + ks.length + 2 + 1 = r + ks.length + 3 := by omega
    have := runDs_markers ac fns env ks r
    simp only [markers] at this
    simp [runDs_nil_any, h2, this]

theorem markers_reverse (ks : List Int) : (markers ks).reverse = markers ks.reverse := by
  simp [markers, List.map_reverse]

/-- **LIFO, exactly once, on every exit.** -/
theorem defer_lifo (ac : Bool) (fns : List Fn) (ks : List Int) (s : Stmt) (n : Nat)
    (hn : 3 ≤ n) (env env1 : Env) (o : D.Out) (t : List Int)
    (h : D.execS ac fns n env s = (o, env1, t, []))
    (hexit : o = .norm ∨ o = .brk ∨ o = .cont ∨ (∃ v, o = .ret v) ∨
      (∃ e p, o = .thrw e p ∧ ac = false)) :
    D.scope ac fns (n + ks.length + 1) env (defers ks s) =
      ((match o with | .thrw e _ => .thrw e [] | o => o), env1, t ++ ks.reverse) := by
  have hd := execS_defers' ac fns s env ks n (by omega) o env1 t [] h
  have hr : D.runDs ac fns (n + ks.length) env1 (markers ks).reverse = some (env1, ks.reverse) := by
    rw [markers_reverse]
    have := runDs_markers ac fns env1 ks.reverse (n - 3)
    have h3 : n - 3 + ks.reverse.length + 3 = n + ks.length := by simp; omega
    rw [h3] at this
    exact this
  simp only [D.scope, hd, List.append_nil]
  rcases hexit with rfl | rfl | rfl | ⟨v, rfl⟩ | ⟨e, p, rfl, rfl⟩ <;> simp [hr]

/-- **Pending until after the `catch` body.** With `ac = true`, an error leaves the scope
with nothing printed by the deferred statements; they are pending, in reverse order. -/
theorem defer_pending_after_catch (fns : List Fn) (ks : List Int) (s : Stmt) (n : Nat)
    (hn : 1 ≤ n) (env env1 : Env) (e : Err) (pend : List Stmt) (t : List Int)
    (h : D.execS true fns n env s = (.thrw e pend, env1, t, [])) :
    D.scope true fns (n + ks.length + 1) env (defers ks s) =
      (.thrw e (pend ++ markers ks.reverse), env1, t) := by
  have hd := execS_defers' true fns s env ks n hn _ env1 t [] h
  simp [D.scope, hd, markers_reverse]

/-- The `do`/`catch` of the order theorems: the body schedules markers `ks` and then runs
`s`, which throws an error of type `ty`; the single clause catches `ty` into `x`. -/
def catchProg (ks : List Int) (s : Stmt) (ty x : Nat) (h : Stmt) : Stmt :=
  .doCatch (defers ks s) (.cons (some ty) x h .nil)

/-- **Order with `ac = true`**: what `s` printed, then the handler, then the deferred
markers in reverse order. -/
theorem catch_order_after_catch (fns : List Fn) (ks : List Int) (s h : Stmt) (ty x : Nat)
    (n : Nat) (hn : 3 ≤ n) (env env1 env3 : Env) (v : Int) (t th : List Int)
    (hs : D.execS true fns n env s = (.thrw ⟨ty, v⟩ [], env1, t, []))
    (hh : D.scope true fns (n + ks.length + 1) (env1.set x (.int v)) h = (.norm, env3, th)) :
    D.execS true fns (n + ks.length + 2) env (catchProg ks s ty x h) =
      (.norm, env3, t ++ th ++ ks.reverse, []) := by
  have hb := defer_pending_after_catch fns ks s n (by omega) env env1 ⟨ty, v⟩ [] t hs
  have hr : D.runDs true fns (n + ks.length + 1) env3 (markers ks.reverse) =
      some (env3, ks.reverse) := by
    have := runDs_markers true fns env3 ks.reverse (n - 2)
    have h3 : n - 2 + ks.reverse.length + 3 = n + ks.length + 1 := by simp; omega
    rw [h3] at this
    exact this
  simp only [catchProg, D.execS, hb, Handlers.findIdx, clauseMatches, beq_self_eq_true,
    ↓reduceIte, Handlers.get, Option.isSome_some, hh, List.nil_append, hr]

/-- **Order with `ac = false`**: what `s` printed, then the deferred markers in reverse
order, then the handler. -/
theorem catch_order_unwind (fns : List Fn) (ks : List Int) (s h : Stmt) (ty x : Nat)
    (n : Nat) (hn : 3 ≤ n) (env env1 env3 : Env) (v : Int) (t th : List Int)
    (hs : D.execS false fns n env s = (.thrw ⟨ty, v⟩ [], env1, t, []))
    (hh : D.scope false fns (n + ks.length + 1) (env1.set x (.int v)) h = (.norm, env3, th)) :
    D.execS false fns (n + ks.length + 2) env (catchProg ks s ty x h) =
      (.norm, env3, t ++ ks.reverse ++ th, []) := by
  have hb := defer_lifo false fns ks s n hn env env1 _ t hs
    (Or.inr (Or.inr (Or.inr (Or.inr ⟨_, _, rfl, rfl⟩))))
  simp only [catchProg, D.execS, hb, Handlers.findIdx, clauseMatches, beq_self_eq_true,
    ↓reduceIte, Handlers.get, Option.isSome_some, hh]
  simp [D.runDs]

/-- The two orders differ whenever a marker is deferred and the handler prints something. -/
theorem catch_orders_differ (ks : List Int) (th t : List Int) (hk : ks ≠ []) (hth : th ≠ [])
    (hdis : ∀ a ∈ th, ∀ b ∈ ks, a ≠ b) :
    t ++ th ++ ks.reverse ≠ t ++ ks.reverse ++ th := by
  intro heq
  simp only [List.append_assoc, List.append_cancel_left_eq] at heq
  obtain ⟨a, as, rfl⟩ := List.exists_cons_of_ne_nil hth
  obtain ⟨b, bs, hb⟩ := List.exists_cons_of_ne_nil (List.reverse_ne_nil_iff.mpr hk)
  rw [hb] at heq
  simp only [List.cons_append, List.cons.injEq] at heq
  have hbk : b ∈ ks := by rw [← List.mem_reverse, hb]; simp
  exact hdis a (by simp) b hbk heq.1

/-! ## The handler search of `findErrorHandler` -/

/-- One iteration of the loop in `findErrorHandler` as written:
`for (handler = context->catchHandler; handler != nullptr; handler = context->catchHandler->prev)`.
`chain` lists the clause types of the enclosing handlers, innermost first; a position is an
index into `chain` (`none` is `nullptr`). The step always goes to the handler after the
innermost one, index 1. -/
def findBuggy (chain : List (Option Nat)) (ty : Nat) : (fuel : Nat) → (cur : Option Nat) →
    Option (Option Nat)
  | 0, _ => none
  | _ + 1, none => some none
  | f + 1, some i =>
    match chain[i]? with
    | none => some none
    | some t =>
      if clauseMatches t ty then some (some i)
      else findBuggy chain ty f (if 1 < chain.length then some 1 else none)

/-- The same loop stepping with `handler->prev`. -/
def findFixed (chain : List (Option Nat)) (ty : Nat) : (fuel : Nat) → (cur : Option Nat) →
    Option (Option Nat)
  | 0, _ => none
  | _ + 1, none => some none
  | f + 1, some i =>
    match chain[i]? with
    | none => some none
    | some t =>
      if clauseMatches t ty then some (some i)
      else findFixed chain ty f (if i + 1 < chain.length then some (i + 1) else none)

/-- **The search as written never returns** (the compiler hangs) when the two innermost
handlers both do not match the error type: `none` means "still looping" at every fuel. -/
theorem findBuggy_never_returns (chain : List (Option Nat)) (ty : Nat)
    (h0 : ∃ t, chain[0]? = some t ∧ clauseMatches t ty = false)
    (h1 : ∃ t, chain[1]? = some t ∧ clauseMatches t ty = false) :
    ∀ fuel, findBuggy chain ty fuel (some 0) = none := by
  obtain ⟨t0, ht0, hm0⟩ := h0
  obtain ⟨t1, ht1, hm1⟩ := h1
  have hlen : 1 < chain.length := by
    have := (List.getElem?_eq_some_iff.mp ht1).1; omega
  have loop1 : ∀ fuel, findBuggy chain ty fuel (some 1) = none := by
    intro fuel
    induction fuel with
    | zero => rfl
    | succ f ih =>
      simp only [findBuggy, ht1, hm1, Bool.false_eq_true, ↓reduceIte, hlen, ih]
  intro fuel
  cases fuel with
  | zero => rfl
  | succ f =>
    simp only [findBuggy, ht0, hm0, Bool.false_eq_true, ↓reduceIte, hlen, loop1]

/-- Stepping with `handler->prev` returns the first matching handler, given enough fuel. -/
theorem findFixed_eq (chain : List (Option Nat)) (ty : Nat) :
    ∀ (i : Nat), i ≤ chain.length →
      findFixed chain ty (chain.length - i + 1) (if i < chain.length then some i else none) =
        some ((List.findIdx? (fun t => clauseMatches t ty) (chain.drop i)).map (· + i)) := by
  intro i hi
  induction h : chain.length - i generalizing i with
  | zero =>
    have : i = chain.length := by omega
    subst this
    simp [findFixed]
  | succ k ih =>
    have hlt : i < chain.length := by omega
    simp only [hlt, ↓reduceIte, findFixed]
    have hget : chain[i]? = some chain[i] := List.getElem?_eq_getElem hlt
    rw [hget]
    simp only
    rw [List.drop_eq_getElem_cons hlt, List.findIdx?_cons]
    split
    · simp_all
    · have := ih (i + 1) (by omega) (by omega)
      rw [this]
      simp only [Option.map_map]
      rw [show ((fun x => x + i) ∘ fun i => i + 1) = (fun x => x + (i + 1)) from by
        funext j; simp only [Function.comp]; omega]

end Slang.Errors

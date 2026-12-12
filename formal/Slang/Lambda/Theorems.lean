/-
Laws of the model in `Slang.Lambda.Model` that a user of lambdas and `slang.functional`
relies on. Every statement is quantified over all functions, lists and sizes.
-/
import Slang.Lambda.Model

namespace Slang.Lambda

/-! ## map on arrays and vectors -/

/-- `a.map(f)` has as many elements as `a` (doc comment, functional.slang:28 and :84). -/
theorem arrMap_length {α β : Type} (f : α → β) (a : List α) :
    (arrMap f a).length = a.length := by
  simp [arrMap]

/-- Element `i` of `a.map(f)` is `f(a[i])`, and there is none where `a` has none. -/
theorem arrMap_getElem? {α β : Type} (f : α → β) (a : List α) (i : Nat) :
    (arrMap f a)[i]? = (a[i]?).map f := by
  simp [arrMap]

/-- `a.map(f).map(g)` is `a.map(g ∘ f)`. -/
theorem arrMap_comp {α β γ : Type} (f : α → β) (g : β → γ) (a : List α) :
    arrMap g (arrMap f a) = arrMap (g ∘ f) a := by
  simp [arrMap]

/-! ## generate -/

/-- `T[n].generate(f)` has `n` elements. -/
theorem arrGenerate_length {α : Type} (n : Nat) (f : Nat → α) :
    (arrGenerate n f).length = n := by
  simp [arrGenerate]

/-- Element `i < n` of `generate(f)` is `f(i)`; there is no element at `i ≥ n`. -/
theorem arrGenerate_getElem? {α : Type} (n : Nat) (f : Nat → α) (i : Nat) :
    (arrGenerate n f)[i]? = if i < n then some (f i) else none := by
  unfold arrGenerate
  by_cases h : i < n
  · simp [h]
  · simp [h]

/-- Mapping over a generated array is generating with the composed function. -/
theorem arrMap_arrGenerate {α β : Type} (n : Nat) (f : Nat → α) (g : α → β) :
    arrMap g (arrGenerate n f) = arrGenerate n (g ∘ f) := by
  apply List.ext_getElem?
  intro i
  rw [arrMap_getElem?, arrGenerate_getElem?, arrGenerate_getElem?]
  by_cases h : i < n <;> simp [h]

/-! ## matrices -/

/-- `m.map(f)` keeps the number of rows and the length of every row. -/
theorem matMap_shape {α β : Type} (f : α → β) (m : List (List α)) :
    (matMap f m).map List.length = m.map List.length := by
  simp [matMap, Function.comp_def]

/-- Element `[i][j]` of `m.map(f)` is `f(m[i][j])`. -/
theorem matMap_getElem? {α β : Type} (f : α → β) (m : List (List α)) (i j : Nat) :
    ((matMap f m)[i]?).bind (·[j]?) = ((m[i]?).bind (·[j]?)).map f := by
  unfold matMap
  cases h : m[i]? <;> simp [h]

/-- `m.map(f).map(g)` is `m.map(g ∘ f)`. -/
theorem matMap_comp {α β γ : Type} (f : α → β) (g : β → γ) (m : List (List α)) :
    matMap g (matMap f m) = matMap (g ∘ f) m := by
  simp [matMap, Function.comp_def]

/-- `matrix<T,r,c>.generate(f)` has `r` rows of length `c`. -/
theorem matGenerate_shape {α : Type} (r c : Nat) (f : Nat → Nat → α) :
    (matGenerate r c f).map List.length = List.replicate r c := by
  apply List.ext_getElem?
  intro i
  unfold matGenerate
  by_cases h : i < r <;> simp [h]

/-- Element `[i][j]` of `generate(f)` is `f(i, j)` inside the bounds and absent outside. -/
theorem matGenerate_getElem? {α : Type} (r c : Nat) (f : Nat → Nat → α) (i j : Nat) :
    ((matGenerate r c f)[i]?).bind (·[j]?) = if i < r ∧ j < c then some (f i j) else none := by
  unfold matGenerate
  by_cases hi : i < r
  · by_cases hj : j < c
    · simp [hi, hj]
    · simp [hi, hj]
  · simp [hi]

/-! ## callees with side effects: one call per element, in index order -/

/-- The result has one element per input element. -/
theorem mapST_length {σ α β : Type} (f : σ → α → σ × β) (s : σ) (a : List α) :
    (mapST f s a).2.length = a.length := by
  induction a generalizing s with
  | nil => rfl
  | cons x xs ih => simp [mapST, ih]

/-- A callee that ignores and keeps the state gives plain `map`. -/
theorem mapST_pure {σ α β : Type} (g : α → β) (s : σ) (a : List α) :
    mapST (fun s x => (s, g x)) s a = (s, arrMap g a) := by
  induction a with
  | nil => rfl
  | cons x xs ih => simp [mapST, ih, arrMap]

/-- A callee that appends its argument to a log sees every element exactly once, in index
order: the final log is the old log followed by the array. -/
theorem mapST_log {α β : Type} (g : α → β) (log : List α) (a : List α) :
    mapST (fun l x => (l ++ [x], g x)) log a = (log ++ a, a.map g) := by
  induction a generalizing log with
  | nil => simp [mapST]
  | cons x xs ih => simp [mapST, ih]

/-- A callee that counts its calls (`IMutatingFunc`-style state, or a global counter) and
returns `h count element`: element `i` of the result is `h (s0 + i) a[i]`, and the counter
ends at `s0 + length`. -/
theorem mapST_counter {α β : Type} (h : Nat → α → β) (s0 : Nat) (a : List α) :
    mapST (fun s x => (s + 1, h s x)) s0 a =
      (s0 + a.length, List.zipWith h (List.range' s0 a.length) a) := by
  induction a generalizing s0 with
  | nil => simp [mapST]
  | cons x xs ih =>
    simp only [mapST, ih, List.length_cons, List.range'_succ, List.zipWith_cons_cons]
    rw [show s0 + 1 + xs.length = s0 + (xs.length + 1) by omega]

/-- `generate` with a logging callee calls it with `0, 1, ..., n-1` in that order. -/
theorem generateST_log {α : Type} (g : Nat → α) (log : List Nat) (n : Nat) :
    generateST (fun l i => (l ++ [i], g i)) n log = (log ++ List.range n, arrGenerate n g) := by
  unfold generateST
  rw [mapST_log]
  congr 1
  apply List.ext_getElem?
  intro i
  rw [arrGenerate_getElem?]
  by_cases h : i < n <;> simp [h]

/-- The prefix of the visiting order made of the first `r` rows has `r * c` entries. -/
theorem matOrder_length (r c : Nat) : (matOrder r c).length = r * c := by
  induction r with
  | zero => simp [matOrder]
  | succ r ih =>
    unfold matOrder at *
    rw [List.range_succ, List.flatMap_append, List.length_append, ih]
    simp [Nat.succ_mul]

/-- The order of a matrix operation is row by row: position `i * c + j` of the visiting
order is `(i, j)`. -/
theorem matOrder_getElem? (r c i j : Nat) (hi : i < r) (hj : j < c) :
    (matOrder r c)[i * c + j]? = some (i, j) := by
  induction r generalizing i with
  | zero => omega
  | succ r ih =>
    have hsplit : matOrder (r + 1) c = matOrder r c ++ (List.range c).map (fun j => (r, j)) := by
      unfold matOrder
      rw [List.range_succ, List.flatMap_append]
      simp
    rw [hsplit]
    by_cases h : i < r
    · have hl : i * c + j < (matOrder r c).length := by
        rw [matOrder_length]
        have : i * c + j < (i + 1) * c := by rw [Nat.succ_mul]; omega
        have : (i + 1) * c ≤ r * c := Nat.mul_le_mul_right c h
        omega
      rw [List.getElem?_append_left hl]
      exact ih i h
    · have hir : i = r := by omega
      subst hir
      rw [List.getElem?_append_right (by rw [matOrder_length]; omega), matOrder_length]
      simp [hj]

/-! ## closures capture by value -/

/-- Applying a closure does not read the caller's local variables: the result value and the
updated closure are the same whatever locals (and read-only set) the caller has. This is
capture by value: what the lambda body sees is the copy made when the lambda was evaluated. -/
theorem apply_clo_ignores_caller_locals (k : Nat) (isMut : Bool) (ps : List String) (body : List Stmt)
    (env : Env) (args : List Val) (s : St) (l' : Env) (r' : List String) :
    (apply .byValue (k + 1) isMut (.clo ps body env) args { s with loc := l', ro := r' }).map
        (fun p => (p.1, p.2.1.glo, p.2.1.out, p.2.2)) =
      (apply .byValue (k + 1) isMut (.clo ps body env) args s).map
        (fun p => (p.1, p.2.1.glo, p.2.1.out, p.2.2)) := by
  simp only [apply]
  cases bindParams ps args with
  | none => rfl
  | some pe =>
    simp only [Option.bind_eq_bind, Option.bind_some]
    split <;> rfl

/-- The separating program, for every choice of the numbers:
```
int c = v;
let f = (int x) => x + c;
c = w;
out(f(a));
```
-/
def captureProg (v w a : Int) : List Stmt :=
  [.decl "c" (.lit v),
   .decl "f" (.lam ["x"] [.ret (.bin "+" (.var "x") (.var "c"))]),
   .set "c" (.lit w),
   .out (.call (.var "f") [.lit a])]

/-- Under capture by value the program prints `a + v` (the value of `c` when the lambda was
evaluated); under capture by reference it prints `a + w`. The two meanings differ exactly
when `v ≠ w`. -/
theorem capture_by_value_vs_by_ref (v w a : Int)
    (hv : inRange v) (hw : inRange w) (ha : inRange a)
    (hav : inRange (a + v)) (haw : inRange (a + w)) :
    run .byValue 20 [] [] (captureProg v w a) = some [a + v] ∧
    run .byRef 20 [] [] (captureProg v w a) = some [a + w] := by
  simp [run, captureProg, execList, exec, eval, evalList, apply, bindParams, chk, hv, hw, ha,
    hav, haw, lookup, update, binop]

/-- The two meanings give different outputs whenever the assignment changes the value. -/
theorem capture_meanings_differ (v w a : Int)
    (hv : inRange v) (hw : inRange w) (ha : inRange a)
    (hav : inRange (a + v)) (haw : inRange (a + w)) (hne : v ≠ w) :
    run .byValue 20 [] [] (captureProg v w a) ≠ run .byRef 20 [] [] (captureProg v w a) := by
  rw [(capture_by_value_vs_by_ref v w a hv hw ha hav haw).1,
      (capture_by_value_vs_by_ref v w a hv hw ha hav haw).2]
  intro h
  apply hne
  simp at h
  omega

end Slang.Lambda

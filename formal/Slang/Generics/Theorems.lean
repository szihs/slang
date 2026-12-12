/-
Agreement of the substitution semantics and the dictionary-passing semantics of
`Slang.Generics.Core` on well-formed programs, and counterexamples showing that each
well-formedness condition that the compiler does not enforce is needed.
-/
import Slang.Generics.Core

namespace Slang.Generics
open Program

/-- A dictionary environment is valid when its conformance holds. -/
def Valid (P : Program) : Env → Prop
  | .con _ => True
  | .dict c i => P.conforms c i = true

/-- A body run under `dict _ i` is typed under the constraint `i`. -/
def TypedIn (P : Program) : Env → Expr → Prop
  | .con _, _ => True
  | .dict _ i, e => typed P i e = true

theorem find?_congr {α : Type} {p q : α → Bool} (l : List α) (h : ∀ a ∈ l, p a = q a) :
    l.find? p = l.find? q := by
  induction l with
  | nil => rfl
  | cons a l ih =>
    have ha : p a = q a := h a (by simp)
    have hl : l.find? p = l.find? q := ih (fun b hb => h b (by simp [hb]))
    simp only [List.find?_cons, ha, hl]

/-- What a resolution step must deliver: the same body as `resolveS`, and an environment
for the same receiver type that is valid and under which the body is typed. -/
def ResOK (P : Program) (c : Nat) (r : Option (Expr × Env)) (s : Option Expr) : Prop :=
  (r = none ∧ s = none) ∨
  ∃ b env, r = some (b, env) ∧ s = some b ∧ env.ty = c ∧ Valid P env ∧ TypedIn P env b

theorem provided_mem {P : Program} {c m : Nat} {b : Expr} (h : b ∈ P.provided c m) :
    ∃ e ∈ P.mems, e.2.1 = m ∧ e.2.2 = b := by
  unfold provided at h
  rw [List.mem_map] at h
  obtain ⟨e, he, heb⟩ := h
  rw [List.mem_filter] at he
  simp only [Bool.and_eq_true, beq_iff_eq] at he
  exact ⟨e, he.1, he.2.2, heb⟩

theorem resolve_con (P : Program) (hw : WF P) (c m : Nat) :
    ResOK P c (resolveD P (.con c) m) (resolveS P c m) := by
  cases hp : P.provided c m with
  | nil =>
    cases hg : P.gextFind (P.conforms c) m with
    | some g =>
      have hmem := List.mem_of_find?_eq_some hg
      have hpg := List.find?_some hg
      simp only [Bool.and_eq_true] at hpg
      right
      refine ⟨g.2.2, .dict c g.1, ?_, ?_, rfl, hpg.2, hw.typedGexts g hmem⟩
      · simp [resolveD, hp, hg]
      · simp [resolveS, hp, hg]
    | none =>
      cases hd : P.dfltFind (fun i => P.conforms c i && P.isReq i m) m with
      | some d =>
        have hmem := List.mem_of_find?_eq_some hd
        have hpd := List.find?_some hd
        simp only [Bool.and_eq_true] at hpd
        right
        refine ⟨d.2.2, .dict c d.1, ?_, ?_, rfl, hpd.2.1, hw.typedDflts d hmem⟩
        · simp [resolveD, hp, hg, hd]
        · simp [resolveS, hp, hg, hd]
      | none =>
        left
        exact ⟨by simp [resolveD, hp, hg, hd], by simp [resolveS, hp, hg, hd]⟩
  | cons b t =>
    cases t with
    | nil =>
      right
      exact ⟨b, .con c, by simp [resolveD, hp], by simp [resolveS, hp], rfl, trivial, trivial⟩
    | cons b2 t2 =>
      left
      exact ⟨by simp [resolveD, hp], by simp [resolveS, hp]⟩

theorem filter_key_length {α : Type} (key : α → Nat × Nat) (k : Nat × Nat) :
    ∀ (l : List α), (l.map key).Nodup → (l.filter (fun e => key e == k)).length ≤ 1
  | [], _ => by simp
  | e :: l, hnd => by
    rw [List.map_cons, List.nodup_cons] at hnd
    have ih := filter_key_length key k l hnd.2
    by_cases he : key e = k
    · have hnil : l.filter (fun e => key e == k) = [] := by
        rw [List.filter_eq_nil_iff]
        intro e' he' hk
        simp only [beq_iff_eq] at hk
        exact hnd.1 (List.mem_map.mpr ⟨e', he', hk.trans he.symm⟩)
      simp [List.filter_cons, he, hnil]
    · have hf : (key e == k) = false := by simpa using he
      simp only [List.filter_cons, hf]
      exact ih

theorem provided_cases (P : Program) (hw : WF P) (c m : Nat) :
    P.provided c m = [] ∨ ∃ b, P.provided c m = [b] := by
  have h : (P.provided c m).length ≤ 1 := by
    have hf := filter_key_length (fun e : Nat × Nat × Expr => (e.1, e.2.1)) (c, m) P.mems hw.coherent
    have heq : (fun e : Nat × Nat × Expr => ((e.1, e.2.1) == (c, m))) =
        (fun e : Nat × Nat × Expr => e.1 == c && e.2.1 == m) := by
      funext e
      cases e with
      | mk a r => cases r with
        | mk b t =>
          rfl
    rw [heq] at hf
    simpa [provided] using hf
  rcases hq : P.provided c m with _ | ⟨b, _ | ⟨b2, t⟩⟩
  · exact Or.inl rfl
  · exact Or.inr ⟨b, rfl⟩
  · rw [hq] at h; simp at h

theorem isReq_mem {P : Program} {i m : Nat} (h : P.isReq i m = true) : (i, m) ∈ P.reqs := by
  simpa [isReq] using h

theorem resolve_dict (P : Program) (hw : WF P) (c i m : Nat) (hv : P.conforms c i = true)
    (ht : (P.isReq i m || P.gexts.any (fun g => g.1 == i && g.2.1 == m)) = true) :
    ResOK P c (resolveD P (.dict c i) m) (resolveS P c m) := by
  unfold resolveD
  by_cases hr : P.isReq i m = true
  · -- a requirement: the witness table entry
    simp only [hr, ite_true]
    unfold witness resolveS
    rcases provided_cases P hw c m with hp | ⟨b, hp⟩
    · rw [hp]
      simp only
      -- no generic-extension member can carry a requirement's name
      have hgx : P.gextFind (P.conforms c) m = none := by
        unfold gextFind
        rw [List.find?_eq_none]
        intro g hg hpg
        simp only [Bool.and_eq_true, beq_iff_eq] at hpg
        exact (hw.gextFresh g hg).2 (i, m) (isReq_mem hr) hpg.1.symm
      rw [hgx]
      simp only
      -- the default lookups select the same entry
      have hsame : P.dfltFind (fun i' => P.conforms c i' && P.isReq i' m) m
          = P.dfltFind (fun i' => i' == i) m := by
        unfold dfltFind
        apply find?_congr
        intro d _
        by_cases hdm : d.2.1 = m
        · simp only [hdm, beq_self_eq_true, Bool.true_and]
          by_cases hdi : d.1 = i
          · simp [hdi, hv, hr]
          · have : P.isReq d.1 m = false := by
              cases hq : P.isReq d.1 m
              · rfl
              · exact absurd (hw.reqUnique _ (isReq_mem hq) _ (isReq_mem hr) rfl) hdi
            simp [this, hdi]
        · have hf : (d.2.1 == m) = false := by simpa using hdm
          simp only [hf, Bool.false_and]
      rw [hsame]
      cases hd : P.dfltFind (fun i' => i' == i) m with
      | some d =>
        have hmem := List.mem_of_find?_eq_some hd
        have hp' := List.find?_some hd
        simp only [Bool.and_eq_true, beq_iff_eq] at hp'
        right
        refine ⟨d.2.2, .dict c i, rfl, rfl, rfl, hv, ?_⟩
        have := hw.typedDflts d hmem
        rw [hp'.2] at this
        exact this
      | none => left; exact ⟨rfl, rfl⟩
    · rw [hp]
      right
      exact ⟨b, .con c, rfl, rfl, rfl, trivial, trivial⟩
  · -- not a requirement: a generic-extension member on `i`
    have hrf : P.isReq i m = false := by simpa using hr
    simp only [hrf, Bool.false_eq_true, ite_false]
    simp only [hrf, Bool.false_or, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at ht
    obtain ⟨g0, hg0, hg0i, hg0m⟩ := ht
    have hpe : P.provided c m = [] := by
      cases hq : P.provided c m with
      | nil => rfl
      | cons b _ =>
        have : b ∈ P.provided c m := by rw [hq]; simp
        obtain ⟨e, he, hem, _⟩ := provided_mem this
        exact absurd (hem.trans hg0m.symm) ((hw.gextFresh g0 hg0).1 e he)
    have hsame : P.gextFind (P.conforms c) m = P.gextFind (fun i' => i' == i) m := by
      unfold gextFind
      apply find?_congr
      intro g hg
      by_cases hgm : g.2.1 = m
      · have hgi : g.1 = i := (hw.gextUnique g hg g0 hg0 (hgm.trans hg0m.symm)).trans hg0i
        simp [hgm, hgi, hv]
      · have hf : (g.2.1 == m) = false := by simpa using hgm
        simp only [hf, Bool.false_and]
    unfold resolveS
    rw [hpe]
    simp only
    rw [hsame]
    cases hgf : P.gextFind (fun i' => i' == i) m with
    | some g =>
      have hmem := List.mem_of_find?_eq_some hgf
      have hp' := List.find?_some hgf
      simp only [Bool.and_eq_true, beq_iff_eq] at hp'
      right
      refine ⟨g.2.2, .dict c i, rfl, rfl, rfl, hv, ?_⟩
      have := hw.typedGexts g hmem
      rw [hp'.2] at this
      exact this
    | none =>
      exfalso
      unfold gextFind at hgf
      rw [List.find?_eq_none] at hgf
      exact hgf g0 hg0 (by simp [hg0i, hg0m])

/-- **Agreement.**  On a well-formed program, for every fuel, every valid environment and
every expression typed in it, dictionary passing gives the same result as specialization
by substitution. -/
theorem agree (P : Program) (hw : WF P) :
    ∀ (n : Nat) (env : Env) (x : Int) (e : Expr), Valid P env → TypedIn P env e →
      evalD P n env x e = evalS P n env.ty x e := by
  intro n
  induction n with
  | zero => intro env x e _ _; simp [evalD, evalS]
  | succ n ih =>
    intro env x e hv ht
    -- typing of the subterms
    have tsub : ∀ a, (∀ i, typed P i e = true → typed P i a = true) → TypedIn P env a := by
      intro a h
      cases env with
      | con _ => trivial
      | dict _ i => exact h i ht
    cases e with
    | lit k => simp [evalD, evalS]
    | arg => simp [evalD, evalS]
    | add a b =>
      have ha := ih env x a hv (tsub a (fun i h => by simp [typed] at h; exact h.1))
      have hb := ih env x b hv (tsub b (fun i h => by simp [typed] at h; exact h.2))
      simp [evalD, evalS, ha, hb]
    | mul a b =>
      have ha := ih env x a hv (tsub a (fun i h => by simp [typed] at h; exact h.1))
      have hb := ih env x b hv (tsub b (fun i h => by simp [typed] at h; exact h.2))
      simp [evalD, evalS, ha, hb]
    | self m a =>
      have ha := ih env x a hv (tsub a (fun i h => by simp only [typed, Bool.and_eq_true] at h; exact h.2))
      have hres : ResOK P env.ty (resolveD P env m) (resolveS P env.ty m) := by
        cases env with
        | con c => exact resolve_con P hw c m
        | dict c i =>
          simp only [TypedIn, typed, Bool.and_eq_true] at ht
          exact resolve_dict P hw c i m hv ht.1
      simp only [evalD, evalS, ha]
      cases evalS P n env.ty x a with
      | none => rfl
      | some v =>
        simp only [bind, Option.bind]
        rcases hres with ⟨h1, h2⟩ | ⟨b, env', h1, h2, h3, h4, h5⟩
        · simp [h1, h2]
        · rw [h1, h2]
          simp only [bind, Option.bind]
          rw [← h3]
          exact ih env' v b h4 h5
    | on c' m a =>
      have ha := ih env x a hv (tsub a (fun i h => by simp only [typed] at h; exact h))
      have hres := resolve_con P hw c' m
      simp only [evalD, evalS, ha]
      cases evalS P n env.ty x a with
      | none => rfl
      | some v =>
        simp only [bind, Option.bind]
        rcases hres with ⟨h1, h2⟩ | ⟨b, env', h1, h2, h3, h4, h5⟩
        · simp [h1, h2]
        · rw [h1, h2]
          simp only [bind, Option.bind]
          rw [← h3]
          exact ih env' v b h4 h5
    | gen f a =>
      have ha := ih env x a hv (tsub a (fun i h => by simp only [typed, Bool.and_eq_true] at h; exact h.2))
      simp only [evalD, evalS, ha]
      cases evalS P n env.ty x a with
      | none => rfl
      | some v =>
        simp only [bind, Option.bind]
        cases hf : P.gfuns[f]? with
        | none => rfl
        | some fb =>
          obtain ⟨i, b⟩ := fb
          have htb : typed P i b = true := hw.typedGfuns (i, b) (List.mem_of_getElem? hf)
          simp only [bind, Option.bind]
          cases env with
          | con c =>
            simp only [Env.ty]
            by_cases hc : P.conforms c i = true
            · simp only [hc, ite_true]
              exact ih (.dict c i) v b hc htb
            · simp [hc]
          | dict c i' =>
            simp only [TypedIn, typed, Bool.and_eq_true, hf, beq_iff_eq] at ht
            have hii : i = i' := ht.1
            subst hii
            simp only [Env.ty, beq_self_eq_true, ite_true]
            simp only [Valid] at hv
            simp only [hv, ite_true]
            exact ih (.dict c i) v b hv htb
    | genAt f c' a =>
      have ha := ih env x a hv (tsub a (fun i h => by simp only [typed] at h; exact h))
      simp only [evalD, evalS, ha]
      cases evalS P n env.ty x a with
      | none => rfl
      | some v =>
        simp only [bind, Option.bind]
        cases hf : P.gfuns[f]? with
        | none => rfl
        | some fb =>
          obtain ⟨i, b⟩ := fb
          have htb : typed P i b = true := hw.typedGfuns (i, b) (List.mem_of_getElem? hf)
          simp only [bind, Option.bind]
          by_cases hc : P.conforms c' i = true
          · simp only [hc, ite_true]
            exact ih (.dict c' i) v b hc htb
          · simp [hc]

/-- Corollary for a top-level expression in concrete code (the `result(idx, x)` of the
harness): every concrete expression is run in a concrete environment. -/
theorem agree_top (P : Program) (hw : WF P) (n : Nat) (c : Nat) (x : Int) (e : Expr) :
    evalD P n (.con c) x e = evalS P n c x e :=
  agree P hw n (.con c) x e trivial trivial

/-! ## Counterexamples: each condition the compiler does not check is needed.

Names used below: interface `0` (`I`), interface `1` (`J`), type `0` (`S`), type `1`;
member `0` (`m`), member `1` (`k`); generic function `0`. -/

/-- `gextFresh` is needed.  `struct S : I { int k() {} int m(x) { return 2; } }`,
`extension<T : I> T { int m(x) { return 3; } }`, `int f<T : I>(T t, x) { return t.m(x); }`.
Substitution resolves `S.m` to the member of `S` (spec types-extension.md:296-298 "the one
in the concrete type takes precedence"); the checked generic body resolved `t.m` to the
extension member.  The compiler prints `3` for `f(s, x)` and `2` for `s.m(x)`. -/
def shadowProg : Program where
  reqs := [(0, 1)]
  mems := [(0, 1, .lit 0), (0, 0, .lit 2)]
  confs := [(0, 0)]
  gexts := [(0, 0, .lit 3)]
  gfuns := [(0, .self 0 .arg)]

theorem shadow_disagrees :
    evalD shadowProg 5 (.con 1) 0 (.genAt 0 0 .arg) = some 3 ∧
    evalS shadowProg 5 1 0 (.genAt 0 0 .arg) = some 2 := by
  decide

/-- `coherent` is needed, and without it the dictionary result depends on declaration
order.  `struct S {}`, `extension S : I { int m(x) { return 1; } }`,
`extension S : I { int m(x) { return 2; } }`: the direct call is ambiguous (`none`), the
generic call takes the first block.  The compiler prints `1`, and `2` with the blocks
swapped; the direct call is E39999. -/
def dupProg (first second : Int) : Program where
  reqs := [(0, 0)]
  mems := [(0, 0, .lit first), (0, 0, .lit second)]
  confs := [(0, 0)]
  gfuns := [(0, .self 0 .arg)]

theorem incoherent_order_dependent :
    evalD (dupProg 1 2) 5 (.con 1) 0 (.genAt 0 0 .arg) = some 1 ∧
    evalD (dupProg 2 1) 5 (.con 1) 0 (.genAt 0 0 .arg) = some 2 ∧
    evalS (dupProg 1 2) 5 1 0 (.genAt 0 0 .arg) = none ∧
    evalD (dupProg 1 2) 5 (.con 1) 0 (.on 0 0 .arg) = none := by
  decide

/-- `reqUnique` is needed.  `interface I { int m(x) { return 1; } }`,
`interface J { int m(x) { return 2; } }`, `struct S : I, J {}`,
`int f<T : J>(T t, x) { return t.m(x); }`: the dictionary for `S : J` uses `J`'s default,
substitution finds the first default among the interfaces `S` conforms to. -/
def twoReqProg : Program where
  reqs := [(0, 0), (1, 0)]
  dflts := [(0, 0, .lit 1), (1, 0, .lit 2)]
  confs := [(0, 0), (0, 1)]
  gfuns := [(1, .self 0 .arg)]

theorem samename_requirements_disagree :
    evalD twoReqProg 5 (.con 1) 0 (.genAt 0 0 .arg) = some 2 ∧
    evalS twoReqProg 5 1 0 (.genAt 0 0 .arg) = some 1 := by
  decide

/-- `typedBodies` is needed: an unchecked generic body that calls a member the
constraint does not provide fails in the dictionary semantics but succeeds after
substitution (the C++-template behaviour the user guide contrasts with, 06:97). -/
def untypedProg : Program where
  mems := [(0, 0, .lit 7)]
  confs := [(0, 0)]
  gfuns := [(0, .self 0 .arg)]

theorem untyped_disagrees :
    evalD untypedProg 5 (.con 1) 0 (.genAt 0 0 .arg) = none ∧
    evalS untypedProg 5 1 0 (.genAt 0 0 .arg) = some 7 := by
  decide

/-- The conditions are satisfiable by programs that use every feature of the fragment:
`agree` is not vacuous.  This is the shape of the harness's `default`/`extension` cases:
a requirement implemented by the type, a requirement left to its default (which calls
another requirement), a generic-extension member, and a generic function calling all three. -/
def richProg : Program where
  reqs := [(0, 0), (0, 1)]
  dflts := [(0, 1, .add (.self 0 .arg) (.lit 1))]
  mems := [(0, 0, .mul .arg (.lit 2)), (1, 0, .add .arg (.lit 5)), (1, 1, .lit 9)]
  confs := [(0, 0), (1, 0)]
  gexts := [(0, 2, .mul (.self 1 .arg) (.lit 3))]
  gfuns := [(0, .add (.self 0 .arg) (.self 2 .arg))]

theorem richProg_wf : WF richProg where
  coherent := by decide
  gextFresh := by decide
  gextUnique := by decide
  reqUnique := by decide
  typedDflts := by decide
  typedGexts := by decide
  typedGfuns := by decide

theorem richProg_values :
    evalS richProg 20 0 0 (.genAt 0 0 (.lit 4)) = some 35 ∧
    evalS richProg 20 0 0 (.genAt 0 1 (.lit 4)) = some 36 := by
  decide

end Slang.Generics

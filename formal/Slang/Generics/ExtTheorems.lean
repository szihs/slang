/-
Agreement of substitution and dictionary passing for the extended calculus
`Slang.Generics.Ext` (inheritance, associated types, `where` clauses, conformance by
extension), and counterexamples for the conditions it adds to `Core`'s.
-/
import Slang.Generics.Ext
import Slang.Generics.Theorems

namespace Slang.Generics.Ext
open Program

def Valid (P : Program) : Env → Prop
  | .con _ => True
  | .dict c is => ∀ i ∈ is, P.conforms c i = true

def TypedIn (P : Program) : Env → Expr → Prop
  | .con _, _ => True
  | .dict _ is, e => typed P is e = true

def ResOK (P : Program) (c : Nat) (r : Option (Expr × Env)) (s : Option Expr) : Prop :=
  (r = none ∧ s = none) ∨
  ∃ b env, r = some (b, env) ∧ s = some b ∧ env.ty = c ∧ Valid P env ∧ TypedIn P env b

section lemmas
variable {P : Program}

theorem mem_of_contains {l : List (Nat × Nat)} {a : Nat × Nat} (h : l.contains a = true) :
    a ∈ l := by simpa using h

theorem anc_trans (hw : WF P) {i j k : Nat} (h1 : P.anc i j = true) (h2 : P.anc j k = true) :
    P.anc i k = true := by
  unfold anc at *
  simp only [Bool.or_eq_true, beq_iff_eq] at h1 h2 ⊢
  rcases h1 with rfl | h1
  · exact h2
  · rcases h2 with rfl | h2
    · exact Or.inr h1
    · right
      have := hw.supTrans _ (mem_of_contains h1) _ (mem_of_contains h2) rfl
      simpa using this

theorem conf_anc (hw : WF P) {c i k : Nat} (hc : P.conforms c i = true) (ha : P.anc i k = true) :
    P.conforms c k = true := by
  unfold anc at ha
  simp only [Bool.or_eq_true, beq_iff_eq] at ha
  rcases ha with rfl | ha
  · exact hc
  · have := hw.confSup _ (mem_of_contains hc) _ (mem_of_contains ha) rfl
    simpa [conforms] using this

theorem valid_sees (hw : WF P) {c : Nat} {is : List Nat} {k : Nat}
    (hv : Valid P (.dict c is)) (hs : P.sees is k = true) : P.conforms c k = true := by
  unfold sees at hs
  rw [List.any_eq_true] at hs
  obtain ⟨i, hi, hik⟩ := hs
  exact conf_anc hw (hv i hi) hik

theorem sees_trans (hw : WF P) {is : List Nat} {j k : Nat}
    (h1 : P.sees is j = true) (h2 : P.anc j k = true) : P.sees is k = true := by
  unfold sees at *
  rw [List.any_eq_true] at *
  obtain ⟨i, hi, hij⟩ := h1
  exact ⟨i, hi, anc_trans hw hij h2⟩

theorem reqOwner_some {is : List Nat} {m k : Nat} (h : P.reqOwner is m = some k) :
    (k, m) ∈ P.reqs ∧ P.sees is k = true := by
  unfold reqOwner at h
  rw [Option.map_eq_some_iff] at h
  obtain ⟨r, hr, hrk⟩ := h
  have hmem := List.mem_of_find?_eq_some hr
  have hp := List.find?_some hr
  simp only [Bool.and_eq_true, beq_iff_eq] at hp
  subst hrk
  refine ⟨?_, hp.2⟩
  have : r = (r.1, m) := by rw [← hp.1]
  rw [this] at hmem
  exact hmem

theorem reqOwner_none {is : List Nat} {m : Nat} (h : P.reqOwner is m = none) :
    ∀ r ∈ P.reqs, r.2 = m → P.sees is r.1 = false := by
  intro r hr hrm
  unfold reqOwner at h
  rw [Option.map_eq_none_iff, List.find?_eq_none] at h
  have := h r hr
  simp only [hrm, beq_self_eq_true, Bool.true_and] at this
  simpa using this

theorem provided_mem {c m : Nat} {b : Expr} (h : b ∈ P.provided c m) :
    ∃ e ∈ P.mems, e.2.1 = m ∧ e.2.2 = b := by
  unfold provided at h
  rw [List.mem_map] at h
  obtain ⟨e, he, heb⟩ := h
  rw [List.mem_filter] at he
  simp only [Bool.and_eq_true, beq_iff_eq] at he
  exact ⟨e, he.1, he.2.2, heb⟩

theorem provided_cases (hw : WF P) (c m : Nat) :
    P.provided c m = [] ∨ ∃ b, P.provided c m = [b] := by
  have h : (P.provided c m).length ≤ 1 := by
    have hf := Slang.Generics.filter_key_length
      (fun e : Nat × Nat × Expr => (e.1, e.2.1)) (c, m) P.mems hw.coherent
    have heq : (fun e : Nat × Nat × Expr => ((e.1, e.2.1) == (c, m))) =
        (fun e : Nat × Nat × Expr => e.1 == c && e.2.1 == m) := by
      funext e
      cases e with
      | mk a r => cases r with
        | mk b t => rfl
    rw [heq] at hf
    simpa [provided] using hf
  rcases hq : P.provided c m with _ | ⟨b, _ | ⟨b2, t⟩⟩
  · exact Or.inl rfl
  · exact Or.inr ⟨b, rfl⟩
  · rw [hq] at h; simp at h

end lemmas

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
      refine ⟨g.2.2, .dict c [g.1], ?_, ?_, rfl, ?_, hw.typedGexts g hmem⟩
      · simp [resolveD, hp, hg]
      · simp [resolveS, hp, hg]
      · intro i hi; simp at hi; subst hi; exact hpg.2
    | none =>
      cases hd : P.dfltFind (fun i => P.conforms c i && P.isReq i m) m with
      | some d =>
        have hmem := List.mem_of_find?_eq_some hd
        have hpd := List.find?_some hd
        simp only [Bool.and_eq_true] at hpd
        right
        refine ⟨d.2.2, .dict c [d.1], ?_, ?_, rfl, ?_, hw.typedDflts d hmem⟩
        · simp [resolveD, hp, hg, hd]
        · simp [resolveS, hp, hg, hd]
        · intro i hi; simp at hi; subst hi; exact hpd.2.1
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

theorem resolve_dict (P : Program) (hw : WF P) (c : Nat) (is : List Nat) (m : Nat)
    (hv : Valid P (.dict c is)) (ht : callable P is m = true) :
    ResOK P c (resolveD P (.dict c is) m) (resolveS P c m) := by
  cases hro : P.reqOwner is m with
  | some k =>
    obtain ⟨hkm, hks⟩ := reqOwner_some hro
    have hck : P.conforms c k = true := valid_sees hw hv hks
    simp only [resolveD, hro]
    unfold witness resolveS
    rcases provided_cases hw c m with hp | ⟨b, hp⟩
    · rw [hp]
      simp only
      cases hg : P.gextFind (P.conforms c) m with
      | some g =>
        have hmem := List.mem_of_find?_eq_some hg
        have hpg := List.find?_some hg
        simp only [Bool.and_eq_true] at hpg
        right
        refine ⟨g.2.2, .dict c [g.1], rfl, rfl, rfl, ?_, hw.typedGexts g hmem⟩
        intro i hi; simp at hi; subst hi; exact hpg.2
      | none =>
        simp only
        have hsame : P.dfltFind (fun i' => P.conforms c i' && P.isReq i' m) m
            = P.dfltFind (fun k' => k' == k) m := by
          unfold dfltFind
          apply Slang.Generics.find?_congr
          intro d _
          by_cases hdm : d.2.1 = m
          · simp only [hdm, beq_self_eq_true, Bool.true_and]
            by_cases hdk : d.1 = k
            · have : P.isReq k m = true := by simpa [isReq] using hkm
              simp [hdk, hck, this]
            · have : P.isReq d.1 m = false := by
                cases hq : P.isReq d.1 m
                · rfl
                · exact absurd (hw.reqUnique _ (mem_of_contains hq) _ hkm rfl) hdk
              simp [this, hdk]
          · have hf : (d.2.1 == m) = false := by simpa using hdm
            simp only [hf, Bool.false_and]
        rw [hsame]
        cases hd : P.dfltFind (fun k' => k' == k) m with
        | some d =>
          have hmem := List.mem_of_find?_eq_some hd
          have hp' := List.find?_some hd
          simp only [Bool.and_eq_true, beq_iff_eq] at hp'
          right
          refine ⟨d.2.2, .dict c [k], rfl, rfl, rfl, ?_, ?_⟩
          · intro i hi; simp at hi; subst hi; exact hck
          · have := hw.typedDflts d hmem
            rw [hp'.2] at this
            exact this
        | none => left; exact ⟨rfl, rfl⟩
    · rw [hp]
      right
      exact ⟨b, .con c, rfl, rfl, rfl, trivial, trivial⟩
  | none =>
    simp only [resolveD, hro]
    have ht' : P.gexts.any (fun g => P.sees is g.1 && g.2.1 == m) = true := by
      simpa [callable, hro] using ht
    rw [List.any_eq_true] at ht'
    obtain ⟨g0, hg0, hg0p⟩ := ht'
    simp only [Bool.and_eq_true, beq_iff_eq] at hg0p
    obtain ⟨hg0s, hg0m⟩ := hg0p
    -- the receiver provides no member named `m`
    have hpe : P.provided c m = [] := by
      cases hq : P.provided c m with
      | nil => rfl
      | cons b _ =>
        exfalso
        have : b ∈ P.provided c m := by rw [hq]; simp
        obtain ⟨e, he, hem, _⟩ := provided_mem this
        have hfr := hw.gextFresh g0 hg0 e he (hem.trans hg0m.symm)
        rw [Option.isSome_iff_exists] at hfr
        obtain ⟨k, hk⟩ := hfr
        obtain ⟨hkm, hks⟩ := reqOwner_some hk
        -- `k` is visible from `[g0.1]`, hence from `is`
        have hks' : P.anc g0.1 k = true := by
          simpa [sees] using hks
        have hsk : P.sees is k = true := sees_trans hw hg0s hks'
        have := reqOwner_none hro (k, g0.2.1) hkm hg0m
        simp only at this
        rw [hsk] at this
        exact Bool.noConfusion this
    have hsame : P.gextFind (P.conforms c) m = P.gextFind (P.sees is) m := by
      unfold gextFind
      apply Slang.Generics.find?_congr
      intro g hg
      by_cases hgm : g.2.1 = m
      · have hgi : g.1 = g0.1 := hw.gextUnique g hg g0 hg0 (hgm.trans hg0m.symm)
        have h1 : P.sees is g.1 = true := hgi ▸ hg0s
        have h2 : P.conforms c g.1 = true := valid_sees hw hv h1
        simp [hgm, h1, h2]
      · have hf : (g.2.1 == m) = false := by simpa using hgm
        simp only [hf, Bool.false_and]
    unfold resolveS
    rw [hpe]
    simp only
    rw [hsame]
    cases hgf : P.gextFind (P.sees is) m with
    | some g =>
      have hmem := List.mem_of_find?_eq_some hgf
      have hp' := List.find?_some hgf
      simp only [Bool.and_eq_true] at hp'
      right
      refine ⟨g.2.2, .dict c [g.1], rfl, rfl, rfl, ?_, hw.typedGexts g hmem⟩
      intro i hi; simp at hi; subst hi; exact valid_sees hw hv hp'.2
    | none =>
      exfalso
      unfold gextFind at hgf
      rw [List.find?_eq_none] at hgf
      have := hgf g0 hg0
      simp [hg0m, hg0s] at this

/-- Resolution of `T.A_t.m` agrees: the associated type is the same concrete type in both
semantics, and the environment the dictionary semantics resolves `m` in is valid. -/
theorem resolve_assoc (P : Program) (hw : WF P) (env : Env) (t m : Nat)
    (hv : Valid P env) (ht : TypedIn P env (.assoc t m .arg)) :
    (P.atyFind env.ty t = none ∧ assocEnv P env t = none) ∨
    ∃ c', P.atyFind env.ty t = some c' ∧
      ResOK P c' ((assocEnv P env t).bind (fun ae => resolveD P ae m)) (resolveS P c' m) := by
  cases env with
  | con c =>
    cases ha : P.atyFind c t with
    | none => left; simp [Env.ty, assocEnv, ha]
    | some c' =>
      right
      refine ⟨c', by simp [Env.ty, ha], ?_⟩
      simp only [assocEnv, ha, Option.map_some, Option.bind_some]
      exact resolve_con P hw c' m
  | dict c is =>
    simp only [TypedIn, typed, Bool.and_eq_true] at ht
    obtain ⟨ht1, _⟩ := ht
    cases haf : P.assocFind (P.sees is) t with
    | none => simp [haf] at ht1
    | some a =>
      obtain ⟨k, t', j⟩ := a
      simp only [haf] at ht1
      have hmem := List.mem_of_find?_eq_some haf
      have hpa := List.find?_some haf
      simp only [Bool.and_eq_true, beq_iff_eq] at hpa
      have hck : P.conforms c k = true := valid_sees hw hv hpa.2
      have hsat := hw.assocSat (c, k) (mem_of_contains hck) (k, t', j) hmem rfl
      simp only [hpa.1] at hsat
      cases hc'' : P.atyFind c t with
      | none => rw [hc''] at hsat; exact absurd hsat (by simp)
      | some c'' =>
      rw [hc''] at hsat
      have hconf := hsat
      right
      refine ⟨c'', by simpa [Env.ty] using hc'', ?_⟩
      simp only [assocEnv, hc'', haf, Option.bind_some, bind, Option.bind, pure]
      apply resolve_dict P hw c'' [j] m
      · intro i hi; simp at hi; subst hi; exact hconf
      · exact ht1

/-- **Agreement** for the extended calculus. -/
theorem agree (P : Program) (hw : WF P) :
    ∀ (n : Nat) (env : Env) (x : Int) (e : Expr), Valid P env → TypedIn P env e →
      evalD P n env x e = evalS P n env.ty x e := by
  intro n
  induction n with
  | zero => intro env x e _ _; simp [evalD, evalS]
  | succ n ih =>
    intro env x e hv ht
    have tsub : ∀ a, (∀ is, typed P is e = true → typed P is a = true) → TypedIn P env a := by
      intro a h
      cases env with
      | con _ => trivial
      | dict _ is => exact h is ht
    -- the common tail of a call: resolution results that are `ResOK` run to the same value
    have tail : ∀ (c : Nat) (v : Int) (r : Option (Expr × Env)) (s : Option Expr),
        ResOK P c r s →
        (r.bind fun p => evalD P n p.2 v p.1) = (s.bind fun b => evalS P n c v b) := by
      intro c v r s h
      rcases h with ⟨h1, h2⟩ | ⟨b, env', h1, h2, h3, h4, h5⟩
      · simp [h1, h2]
      · rw [h1, h2]
        simp only [Option.bind_some]
        rw [← h3]
        exact ih env' v b h4 h5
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
      have ha := ih env x a hv
        (tsub a (fun i h => by simp only [typed, Bool.and_eq_true] at h; exact h.2))
      have hres : ResOK P env.ty (resolveD P env m) (resolveS P env.ty m) := by
        cases env with
        | con c => exact resolve_con P hw c m
        | dict c is =>
          simp only [TypedIn, typed, Bool.and_eq_true] at ht
          exact resolve_dict P hw c is m hv ht.1
      simp only [evalD, evalS, ha]
      cases evalS P n env.ty x a with
      | none => rfl
      | some v =>
        simp only [bind, Option.bind]
        have := tail env.ty v _ _ hres
        cases hr : resolveD P env m <;> cases hs : resolveS P env.ty m <;>
          simp_all [Option.bind]
    | on c' m a =>
      have ha := ih env x a hv (tsub a (fun i h => by simp only [typed] at h; exact h))
      have hres := resolve_con P hw c' m
      simp only [evalD, evalS, ha]
      cases evalS P n env.ty x a with
      | none => rfl
      | some v =>
        simp only [bind, Option.bind]
        have := tail c' v _ _ hres
        cases hr : resolveD P (.con c') m <;> cases hs : resolveS P c' m <;>
          simp_all [Option.bind]
    | assoc t m a =>
      have ha := ih env x a hv
        (tsub a (fun i h => by simp only [typed, Bool.and_eq_true] at h; exact h.2))
      have htA : TypedIn P env (.assoc t m .arg) := by
        cases env with
        | con _ => trivial
        | dict _ is =>
          simp only [TypedIn, typed, Bool.and_eq_true] at ht ⊢
          exact ⟨ht.1, trivial⟩
      have hA := resolve_assoc P hw env t m hv htA
      simp only [evalD, evalS, ha]
      cases evalS P n env.ty x a with
      | none => rfl
      | some v =>
        simp only [bind, Option.bind]
        rcases hA with ⟨h1, h2⟩ | ⟨c', h1, h2⟩
        · simp [h1, h2]
        · have := tail c' v _ _ h2
          rw [h1]
          cases hae : assocEnv P env t with
          | none =>
            cases hs : resolveS P c' m <;>
              simp only [hae, hs, Option.bind_none, Option.bind_some] at this ⊢ <;>
              (try exact this)
          | some ae =>
            cases hr : resolveD P ae m <;> cases hs : resolveS P c' m <;>
              simp only [hae, hr, hs, Option.bind_none, Option.bind_some] at this ⊢ <;>
              (try exact this)
    | gen f a =>
      have ha := ih env x a hv
        (tsub a (fun i h => by simp only [typed, Bool.and_eq_true] at h; exact h.2))
      simp only [evalD, evalS, ha]
      cases evalS P n env.ty x a with
      | none => rfl
      | some v =>
        simp only [bind, Option.bind]
        cases hf : P.gfuns[f]? with
        | none => rfl
        | some fb =>
          obtain ⟨cs, b⟩ := fb
          have htb : typed P cs b = true := hw.typedGfuns (cs, b) (List.mem_of_getElem? hf)
          simp only [bind, Option.bind]
          cases env with
          | con c =>
            simp only [Env.ty]
            by_cases hc : cs.all (P.conforms c) = true
            · simp only [hc, ite_true]
              apply ih (.dict c cs) v b _ htb
              intro i hi
              exact (List.all_eq_true.mp hc) i hi
            · simp [hc]
          | dict c is =>
            simp only [TypedIn, typed, Bool.and_eq_true, hf] at ht
            have hall : cs.all (P.sees is) = true := ht.1
            have hconf : cs.all (P.conforms c) = true := by
              rw [List.all_eq_true] at hall ⊢
              intro i hi
              exact valid_sees hw hv (hall i hi)
            simp only [Env.ty, hall, hconf, ite_true]
            apply ih (.dict c cs) v b _ htb
            intro i hi
            exact (List.all_eq_true.mp hconf) i hi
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
          obtain ⟨cs, b⟩ := fb
          have htb : typed P cs b = true := hw.typedGfuns (cs, b) (List.mem_of_getElem? hf)
          simp only [bind, Option.bind]
          by_cases hc : cs.all (P.conforms c') = true
          · simp only [hc, ite_true]
            apply ih (.dict c' cs) v b _ htb
            intro i hi
            exact (List.all_eq_true.mp hc) i hi
          · simp [hc]

theorem agree_top (P : Program) (hw : WF P) (n c : Nat) (x : Int) (e : Expr) :
    evalD P n (.con c) x e = evalS P n c x e :=
  agree P hw n (.con c) x e trivial trivial

/-! ## Counterexamples for the new conditions

Interfaces `0` (`IA`), `1` (`IB`), `2` (`IC`); type `0` (`S`); member `0` (`a`). -/

/-- `supTrans` is needed: with `IC : IB`, `IB : IA` but the pair `IC : IA` missing from the
inheritance relation, a body constrained by `IC` cannot pass its type parameter to a
function constrained by `IA` (`none`), while substitution runs it.  This is the shape of
F68: the conversion is one step at depth 1 and needs the transitive step at depth 2. -/
def depth2Prog (closed : Bool) : Program where
  supers := [(2, 1), (1, 0)] ++ (if closed then [(2, 0)] else [])
  reqs := [(0, 0)]
  mems := [(0, 0, .lit 1)]
  confs := [(0, 2), (0, 1), (0, 0)]
  gfuns := [([0], .self 0 .arg), ([2], .gen 0 .arg)]

theorem depth2_needs_transitivity :
    evalD (depth2Prog false) 6 (.con 0) 0 (.genAt 1 0 .arg) = none ∧
    evalS (depth2Prog false) 6 0 0 (.genAt 1 0 .arg) = some 1 ∧
    evalD (depth2Prog true) 6 (.con 0) 0 (.genAt 1 0 .arg) = some 1 := by
  decide

/-- `confSup` is needed: `S : IB`, `IB : IA`, but `(S, IA)` missing from the conformance
relation.  The dictionary semantics passes `S` on as an `IA` (`1`); substitution checks the
constraint of the callee and fails. -/
def unclosedProg : Program where
  supers := [(1, 0)]
  reqs := [(0, 0)]
  mems := [(0, 0, .lit 1)]
  confs := [(0, 1)]
  gfuns := [([0], .self 0 .arg), ([1], .gen 0 .arg)]

theorem unclosed_conformance_disagrees :
    evalD unclosedProg 6 (.con 0) 0 (.genAt 1 0 .arg) = some 1 ∧
    evalS unclosedProg 6 0 0 (.genAt 1 0 .arg) = none := by
  decide

/-- `assocSat` is needed: `interface I { associatedtype A : J; }`, `interface J { int k(); }`
with default `k = 4`, and `S : I` defines `A = S2` where `S2` does not conform to `J`. -/
def assocProg : Program where
  reqs := [(1, 1)]
  assocs := [(0, 0, 1)]
  dflts := [(1, 1, .lit 4)]
  atys := [(0, 0, 1)]
  confs := [(0, 0)]
  gfuns := [([0], .assoc 0 1 .arg)]

theorem unsatisfied_assoc_disagrees :
    evalD assocProg 6 (.con 0) 0 (.genAt 0 0 .arg) = some 4 ∧
    evalS assocProg 6 0 0 (.genAt 0 0 .arg) = none := by
  decide

/-- `gextFresh` in its weaker form is still needed when the generic extension supplies a
conformance: `struct S : J { int m() { return 2; } }`, `interface I { int m(); }`,
`extension<T : J> T : I { int m() { return 3; } }`.  A body constrained by `J` sees only the
extension's `m` (3); the source rule picks `S`'s own (2). -/
def gconfShadowProg : Program where
  reqs := [(1, 0)]
  mems := [(0, 0, .lit 2)]
  confs := [(0, 0), (0, 1)]
  gexts := [(0, 0, .lit 3)]
  gfuns := [([0], .self 0 .arg), ([1], .self 0 .arg)]

theorem gconf_shadow_disagrees :
    evalD gconfShadowProg 6 (.con 0) 0 (.genAt 0 0 .arg) = some 3 ∧
    evalS gconfShadowProg 6 0 0 (.genAt 0 0 .arg) = some 2 ∧
    evalD gconfShadowProg 6 (.con 0) 0 (.genAt 1 0 .arg) = some 2 := by
  decide

/-! ## Non-vacuity

A program with a depth-3 chain and a diamond (`ID : IC, IB2`; `IC : IB`; `IB : IA`;
`IB2 : IA`), a default in the base, an associated type constrained by another interface,
a generic extension that supplies a conformance, and a generic function with two
`where` constraints; it is well-formed and the generic call at depth 3 runs. -/
def richProg : Program where
  supers := [(3, 2), (2, 1), (1, 0), (3, 1), (3, 0), (2, 0), (3, 4), (4, 0)]
  reqs := [(0, 0), (0, 1), (5, 2), (6, 3)]
  assocs := [(1, 0, 5)]
  dflts := [(0, 1, .add (.self 0 .arg) (.lit 1))]
  mems := [(0, 0, .mul .arg (.lit 2)), (0, 2, .lit 8), (1, 2, .lit 7)]
  atys := [(0, 0, 1)]
  confs := [(0, 3), (0, 2), (0, 1), (0, 0), (0, 4), (0, 5), (0, 6), (1, 5), (1, 6)]
  gexts := [(5, 3, .add (.self 2 .arg) (.lit 1))]
  gfuns := [([0], .add (.self 0 .arg) (.self 1 .arg)),
            ([3], .add (.gen 0 .arg) (.assoc 0 2 .arg)),
            ([0, 6], .add (.self 0 .arg) (.self 3 .arg))]

theorem richProg_wf : WF richProg where
  coherent := by decide
  gextFresh := by decide
  gextUnique := by decide
  reqUnique := by decide
  supTrans := by decide
  confSup := by decide
  assocSat := by decide
  typedDflts := by decide
  typedGexts := by decide
  typedGfuns := by decide

theorem richProg_values :
    evalD richProg 30 (.con 0) 3 (.genAt 1 0 .arg) = some 20 ∧
    evalS richProg 30 0 3 (.genAt 1 0 .arg) = some 20 ∧
    evalD richProg 30 (.con 0) 3 (.genAt 2 0 .arg) = some 15 := by
  decide

end Slang.Generics.Ext

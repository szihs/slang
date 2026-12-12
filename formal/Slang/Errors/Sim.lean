/-
The lowered meaning agrees with the direct meaning (with deferred statements run while an
error leaves each scope, `ac = false`) for every program of the model and every fuel.
-/
import Slang.Errors.Model

namespace Slang.Errors

open T

def encEp (ctx : List (List (Option Nat))) (r : D.EOut × List Int) : TEOut × List Int :=
  (encE ctx r.1, r.2)

def encSp (fns : List Fn) (ctx : List (List (Option Nat))) (thr : Bool)
    (r : D.Out × Env × List Int × List Stmt) : TOut × Env × List Int × List TStmt :=
  (encO ctx thr r.1, r.2.1, r.2.2.1, r.2.2.2.map (lowerS fns ctx thr))

def encCp (ctx : List (List (Option Nat))) (thr : Bool) (r : D.Out × Env × List Int) :
    TOut × Env × List Int :=
  (encO ctx thr r.1, r.2.1, r.2.2)

theorem resolve_lt : ∀ (ctx : List (List (Option Nat))) ty l i,
    resolve ctx ty = some (l, i) → l < ctx.length
  | [], _, _, _, h => by simp [resolve] at h
  | hs :: rest, ty, l, i, h => by
    simp only [resolve] at h
    split at h
    · simp at h; simp; omega
    · have := resolve_lt rest ty l i h; simp; omega

theorem findIdx_tys (ty : Nat) : ∀ hs : Handlers,
    List.findIdx? (fun t => clauseMatches t ty) hs.tys = hs.findIdx ty
  | .nil => by simp [Handlers.tys, Handlers.findIdx]
  | .cons t x h rest => by
    simp only [Handlers.tys, Handlers.findIdx, List.findIdx?_cons]
    split <;> simp_all [findIdx_tys ty rest]

theorem get_lowerHs (fns : List Fn) (ctx : List (List (Option Nat))) (thr : Bool) :
    ∀ (hs : Handlers) (i : Nat), (lowerHs fns ctx thr hs).get i =
      (hs.get i).map (fun r => (r.1.map (fun _ => r.2.1), lowerS fns ctx thr r.2.2))
  | .nil, _ => by simp [lowerHs, THandlers.get, Handlers.get]
  | .cons t x h rest, 0 => by simp [lowerHs, THandlers.get, Handlers.get]
  | .cons t x h rest, i + 1 => by
    simp only [lowerHs, THandlers.get, Handlers.get]
    exact get_lowerHs fns ctx thr rest i

theorem hdOf_cons_some (hs : List (Option Nat)) (ctx : List (List (Option Nat))) ty i
    (h : List.findIdx? (fun t => clauseMatches t ty) hs = some i) :
    hdOf (hs :: ctx) ty = .label ctx.length i := by
  simp [hdOf, resolve, h]

theorem hdOf_cons_none (hs : List (Option Nat)) (ctx : List (List (Option Nat))) ty
    (h : List.findIdx? (fun t => clauseMatches t ty) hs = none) :
    hdOf (hs :: ctx) ty = hdOf ctx ty := by
  simp [hdOf, resolve, h]

theorem hdOf_label_lt (ctx : List (List (Option Nat))) ty l i
    (h : hdOf ctx ty = .label l i) : l < ctx.length := by
  unfold hdOf at h
  split at h
  · rename_i l' i' hr
    simp at h
    obtain ⟨rfl, rfl⟩ := h
    exact resolve_lt ctx ty _ _ hr
  · simp at h

/-! ### The binds commute with the encoding -/

theorem bindV_enc (ctx) (r : D.EOut × List Int) (k : Val → D.EOut × List Int) :
    encEp ctx (D.bindV r k) = T.bindV (encEp ctx r) (fun v => encEp ctx (k v)) := by
  rcases r with ⟨o, t⟩
  cases o with
  | val v => simp [D.bindV, T.bindV, encEp, encE]
  | thrw e =>
    simp only [D.bindV, encEp, encE, escErr, escape]
    cases hdOf ctx e.ty <;> simp [T.bindV]
  | stuck => simp [D.bindV, T.bindV, encEp, encE]

theorem bindI_enc (ctx) (r : D.EOut × List Int) (k : Int → D.EOut × List Int) :
    encEp ctx (D.bindI r k) = T.bindI (encEp ctx r) (fun v => encEp ctx (k v)) := by
  unfold D.bindI T.bindI
  rw [bindV_enc]
  congr 1
  funext v
  cases v <;> simp [encEp, encE]

theorem stmtE_enc (fns ctx thr env) (r : D.EOut × List Int)
    (k : Val → D.Out × Env × List Int × List Stmt) :
    encSp fns ctx thr (D.stmtE env r k) =
      T.stmtE env (encEp ctx r) (fun v => encSp fns ctx thr (k v)) := by
  rcases r with ⟨o, t⟩
  cases o with
  | val v => simp [D.stmtE, T.stmtE, encSp, encEp, encE]
  | thrw e =>
    simp only [D.stmtE, encSp, encEp, encE, escErr, escape, encO]
    cases hdOf ctx e.ty <;> simp [T.stmtE]
  | stuck => simp [D.stmtE, T.stmtE, encSp, encEp, encE, encO]

theorem stmtI_enc (fns ctx thr env) (r : D.EOut × List Int)
    (k : Int → D.Out × Env × List Int × List Stmt) :
    encSp fns ctx thr (D.stmtI env r k) =
      T.stmtI env (encEp ctx r) (fun v => encSp fns ctx thr (k v)) := by
  unfold D.stmtI T.stmtI
  rw [stmtE_enc]
  congr 1
  funext v
  cases v <;> simp [encSp, encO]

theorem encO_norm (ctx thr) (o : D.Out) : encO ctx thr o = .norm ↔ o = .norm := by
  cases o <;> simp [encO]
  rename_i e _
  cases hdOf ctx e.ty <;> simp

theorem encO_stuck (ctx thr) (o : D.Out) : encO ctx thr o = .stuck ↔ o = .stuck := by
  cases o <;> simp [encO]
  rename_i e _
  cases hdOf ctx e.ty <;> simp

/-- Without `ac`, a scope never leaves with pending deferred statements. -/
theorem scope_thrw_nil (fns : List Fn) (n : Nat) (env : Env) (s : Stmt) (e : Err)
    (pend : List Stmt) (env' : Env) (t : List Int)
    (h : D.scope false fns n env s = (.thrw e pend, env', t)) : pend = [] := by
  cases n with
  | zero => simp [D.scope] at h
  | succ n =>
    simp only [D.scope] at h
    split at h
    · simp at h
    · simp only [Bool.false_eq_true, ↓reduceIte] at h
      split at h <;> simp at h
      exact h.1.2
    · split at h <;> simp at h
      obtain ⟨h1, -, -⟩ := h
      subst h1
      simp_all

@[simp] theorem encEp_val (ctx) (v : Val) (t : List Int) : encEp ctx (.val v, t) = (.val v, t) := rfl
@[simp] theorem encEp_stuck (ctx) (t : List Int) : encEp ctx (.stuck, t) = (.stuck, t) := rfl

theorem encEp_ite (ctx) (c : Prop) [Decidable c] (a b : D.EOut × List Int) :
    encEp ctx (if c then a else b) = if c then encEp ctx a else encEp ctx b := by
  split <;> rfl

theorem D.runDs_nil (fns : List Fn) (n : Nat) (env : Env) :
    D.runDs false fns n env [] = some (env, []) := by
  cases n <;> simp [D.runDs]

theorem tryHd_some (fns : List Fn) ctx f fty body (hf : fns[f]? = some ⟨some fty, body⟩) :
    tryHd fns ctx f = hdOf ctx fty := by
  simp [tryHd, hf]

theorem hdOf_nil (ty : Nat) : hdOf [] ty = .propagate := rfl

/-- The simulation, for expressions, statements, scopes and lists of deferred statements. -/
theorem sim_all (fns : List Fn) : ∀ n : Nat,
    (∀ ctx env e, T.evalE (fns.map (lowerFn fns)) n env (lowerE fns ctx e) =
        encEp ctx (D.evalE false fns n env e)) ∧
    (∀ ctx thr env s, T.execS (fns.map (lowerFn fns)) n env (lowerS fns ctx thr s) =
        encSp fns ctx thr (D.execS false fns n env s)) ∧
    (∀ ctx thr env s, T.scope (fns.map (lowerFn fns)) n env (lowerS fns ctx thr s) =
        encCp ctx thr (D.scope false fns n env s)) ∧
    (∀ ctx thr env ds, T.runDs (fns.map (lowerFn fns)) n env (ds.map (lowerS fns ctx thr)) =
        D.runDs false fns n env ds) := by
  intro n
  induction n with
  | zero =>
    refine ⟨?_, ?_, ?_, ?_⟩
    · intro ctx env e; simp [T.evalE, D.evalE, encEp, encE]
    · intro ctx thr env s; simp [T.execS, D.execS, encSp, encO]
    · intro ctx thr env s; simp [T.scope, D.scope, encCp, encO]
    · intro ctx thr env ds; cases ds <;> simp [T.runDs, D.runDs]
  | succ n ih =>
    obtain ⟨ihE, ihS, ihC, ihR⟩ := ih
    -- deferred statements
    have hR : ∀ ctx thr env ds, T.runDs (fns.map (lowerFn fns)) (n + 1) env
        (ds.map (lowerS fns ctx thr)) = D.runDs false fns (n + 1) env ds := by
      intro ctx thr env ds
      cases ds with
      | nil => simp [T.runDs, D.runDs]
      | cons d ds =>
        simp only [List.map_cons, T.runDs, D.runDs, ihC]
        rcases h : D.scope false fns n env d with ⟨o, env1, t⟩
        cases o with
        | norm => simp [encCp, encO, ihR]
        | thrw e pend =>
          simp only [encCp, encO]
          cases hdOf ctx e.ty <;> simp
        | _ => simp [encCp, encO]
    -- expressions
    have hE : ∀ ctx env e, T.evalE (fns.map (lowerFn fns)) (n + 1) env (lowerE fns ctx e) =
        encEp ctx (D.evalE false fns (n + 1) env e) := by
      intro ctx env e
      cases e with
      | lit k => simp [T.evalE, D.evalE, lowerE, encEp, encE]
      | var x => simp [T.evalE, D.evalE, lowerE, encEp, encE]
      | bin op a b =>
        simp only [T.evalE, D.evalE, lowerE, bindI_enc, ihE, encEp_val]
      | land a b =>
        simp only [T.evalE, D.evalE, lowerE, bindI_enc, ihE, encEp_ite, encEp_val]
      | lor a b =>
        simp only [T.evalE, D.evalE, lowerE, bindI_enc, ihE, encEp_ite, encEp_val]
      | cond c a b =>
        simp only [T.evalE, D.evalE, lowerE, bindI_enc, ihE, encEp_ite]
      | none => simp [T.evalE, D.evalE, lowerE, encEp, encE]
      | some a => simp only [T.evalE, D.evalE, lowerE, bindI_enc, ihE, encEp_val]
      | hasValue a =>
        simp only [T.evalE, D.evalE, lowerE, bindV_enc, ihE]
        congr 1; funext v
        cases v <;> simp [encEp, encE]
      | value a =>
        simp only [T.evalE, D.evalE, lowerE, bindV_enc, ihE]
        congr 1; funext v
        rcases v with _ | (_ | _) <;> simp [encEp, encE]
      | call f a =>
        simp only [T.evalE, D.evalE, lowerE, bindV_enc, ihE]
        congr 1; funext v
        simp only [List.getElem?_map]
        cases hf : fns[f]? with
        | none => simp [encEp, encE]
        | some fn =>
          rcases fn with ⟨thrs, body⟩
          cases thrs with
          | some fty => simp [lowerFn, encEp, encE]
          | none =>
            simp only [Option.map_some, lowerFn, Option.isSome_none, Bool.false_eq_true,
              ↓reduceIte, ihC]
            rcases h : D.scope false fns n (Env.empty.set 0 v) body with ⟨o, env1, t⟩
            cases o with
            | thrw e pend => simp [encCp, encO, hdOf_nil, encEp, encE]
            | _ => simp [encCp, encO, encEp, encE]
      | tryCall f a =>
        simp only [T.evalE, D.evalE, lowerE, bindV_enc, ihE]
        congr 1; funext v
        simp only [List.getElem?_map]
        cases hf : fns[f]? with
        | none => simp [encEp, encE]
        | some fn =>
          rcases fn with ⟨thrs, body⟩
          cases thrs with
          | none => simp [lowerFn, encEp, encE]
          | some fty =>
            simp only [Option.map_some, lowerFn, Option.isSome_some, Bool.not_true,
              Bool.false_eq_true, ↓reduceIte, ihC]
            rcases h : D.scope false fns n (Env.empty.set 0 v) body with ⟨o, env1, t⟩
            cases o with
            | thrw e pend =>
              have hp := scope_thrw_nil fns n _ body e pend env1 t h
              subst hp
              simp [encCp, encO, hdOf_nil, encEp, encE, D.runDs_nil, escErr,
                tryHd_some fns ctx f fty body hf]
            | _ => simp [encCp, encO, encEp, encE]
    -- statements
    have hS : ∀ ctx thr env s, T.execS (fns.map (lowerFn fns)) (n + 1) env
        (lowerS fns ctx thr s) = encSp fns ctx thr (D.execS false fns (n + 1) env s) := by
      intro ctx thr env s
      cases s with
      | skip => simp [T.execS, D.execS, lowerS, encSp, encO]
      | brk => simp [T.execS, D.execS, lowerS, encSp, encO]
      | cont => simp [T.execS, D.execS, lowerS, encSp, encO]
      | defer d => simp [T.execS, D.execS, lowerS, encSp, encO]
      | block d =>
        simp only [T.execS, D.execS, lowerS, ihC]
        rcases D.scope false fns n env d with ⟨o, env1, t⟩
        simp [encCp, encSp]
      | seq a b =>
        simp only [T.execS, D.execS, lowerS, ihS]
        rcases h : D.execS false fns n env a with ⟨o, env1, t1, ds1⟩
        cases o with
        | norm =>
          simp only [encSp, encO, ihS]
          rcases D.execS false fns n env1 b with ⟨o2, env2, t2, ds2⟩
          simp [List.map_append]
        | thrw e pend =>
          simp only [encSp, encO]
          cases hdOf ctx e.ty <;> simp
        | _ => simp [encSp, encO]
      | assign x e =>
        simp only [T.execS, D.execS, lowerS, ihE, stmtE_enc]
        rfl
      | emit e =>
        simp only [T.execS, D.execS, lowerS, ihE, stmtI_enc]
        rfl
      | ret e =>
        cases thr with
        | true =>
          simp only [T.execS, D.execS, lowerS, ihE, stmtE_enc, ↓reduceIte]
          rfl
        | false =>
          simp only [T.execS, D.execS, lowerS, ihE, stmtE_enc, Bool.false_eq_true, ↓reduceIte]
          rfl
      | throw ty e =>
        simp only [D.execS, lowerS, stmtI_enc]
        cases hr : resolve ctx ty with
        | none =>
          simp only [T.execS, ihE]
          congr 1; funext k
          simp [encSp, encO, hdOf, hr]
        | some li =>
          rcases li with ⟨l, i⟩
          simp only [T.execS, ihE]
          congr 1; funext k
          simp [encSp, encO, hdOf, hr]
      | ite c a b =>
        simp only [T.execS, D.execS, lowerS, ihE, stmtI_enc]
        congr 1; funext k
        by_cases hk : truthy k = true
        · simp only [hk, ↓reduceIte, ihC]
          rcases D.scope false fns n env a with ⟨o, env1, t⟩
          simp [encCp, encSp]
        · simp only [hk, Bool.false_eq_true, ↓reduceIte, ihC]
          rcases D.scope false fns n env b with ⟨o, env1, t⟩
          simp [encCp, encSp]
      | ifLet x e a b =>
        simp only [T.execS, D.execS, lowerS, ihE, stmtE_enc]
        congr 1; funext v
        rcases v with k | (_ | k)
        · simp [encSp, encO]
        · simp only [ihC]
          rcases D.scope false fns n env b with ⟨o, env1, t⟩
          simp [encCp, encSp]
        · simp only [ihC]
          rcases D.scope false fns n (env.set x (.int k)) a with ⟨o, env1, t⟩
          simp [encCp, encSp]
      | «while» c body =>
        simp only [T.execS, D.execS, lowerS, ihE, stmtI_enc]
        congr 1; funext k
        by_cases hk : truthy k = true
        · simp only [hk, ↓reduceIte, ihC]
          rcases D.scope false fns n env body with ⟨o, env1, t⟩
          have hw := ihS ctx thr env1 (.while c body)
          simp only [lowerS] at hw
          cases o with
          | norm =>
            simp only [encCp, encO, hw]
            rcases D.execS false fns n env1 (.while c body) with ⟨o2, env2, t2, ds2⟩
            simp [encSp]
          | cont =>
            simp only [encCp, encO, hw]
            rcases D.execS false fns n env1 (.while c body) with ⟨o2, env2, t2, ds2⟩
            simp [encSp]
          | thrw e pend =>
            simp only [encCp, encO]
            cases hd : hdOf ctx e.ty <;> simp [encSp, encO, hd]
          | _ => simp [encCp, encO, encSp]
        · simp [hk, encSp, encO]
      | doCatch body hs =>
        simp only [T.execS, D.execS, lowerS, ihC]
        rcases h : D.scope false fns n env body with ⟨o, env1, t⟩
        cases o with
        | thrw e pend =>
          have hp := scope_thrw_nil fns n env body e pend env1 t h
          subst hp
          simp only [encCp, encO]
          cases hf : hs.findIdx e.ty with
          | none =>
            have hh : hdOf (hs.tys :: ctx) e.ty = hdOf ctx e.ty :=
              hdOf_cons_none _ _ _ (by rw [findIdx_tys]; exact hf)
            rw [hh]
            cases hd : hdOf ctx e.ty with
            | label l i =>
              have hl := hdOf_label_lt ctx e.ty l i hd
              simp [encSp, encO, hd, Nat.ne_of_lt hl]
            | propagate => simp [encSp, encO, hd]
          | some i =>
            have hh : hdOf (hs.tys :: ctx) e.ty = .label ctx.length i :=
              hdOf_cons_some _ _ _ _ (by rw [findIdx_tys]; exact hf)
            rw [hh]
            simp only [↓reduceIte, get_lowerHs]
            cases hg : hs.get i with
            | none => simp [encSp, encO]
            | some r =>
              rcases r with ⟨cty, x, hbody⟩
              cases cty with
              | none =>
                simp only [Option.map_some, Option.map_none, Option.isSome_none,
                  Bool.false_eq_true, ↓reduceIte, ihC]
                rcases D.scope false fns n env1 hbody with ⟨o2, env3, t2⟩
                cases o2 <;> simp [encCp, encSp, encO, D.runDs_nil]
              | some ty' =>
                simp only [Option.map_some, Option.isSome_some, ↓reduceIte, ihC]
                rcases D.scope false fns n (env1.set x (.int e.v)) hbody with ⟨o2, env3, t2⟩
                cases o2 <;> simp [encCp, encSp, encO, D.runDs_nil]
        | _ => simp [encCp, encSp, encO]
    -- scopes
    have hC : ∀ ctx thr env s, T.scope (fns.map (lowerFn fns)) (n + 1) env
        (lowerS fns ctx thr s) = encCp ctx thr (D.scope false fns (n + 1) env s) := by
      intro ctx thr env s
      simp only [T.scope, D.scope, ihS]
      rcases D.execS false fns n env s with ⟨o, env1, t, ds⟩
      have hrev : (List.map (lowerS fns ctx thr) ds).reverse =
          List.map (lowerS fns ctx thr) ds.reverse := (List.map_reverse ..).symm
      cases o with
      | stuck => simp [encSp, encO, encCp]
      | thrw e pend =>
        simp only [encSp, Bool.false_eq_true, ↓reduceIte]
        have hns : encO ctx thr (.thrw e pend) ≠ .stuck := by
          rw [ne_eq, encO_stuck]; simp
        split
        · rename_i h; exact absurd h.symm (by simp_all)
        · rename_i hh _ _ _ _ heq
          simp at heq
          obtain ⟨rfl, rfl, rfl, rfl⟩ := heq
          rw [hrev, ihR]
          cases D.runDs false fns n env1 ds.reverse with
          | none => simp [encCp, encO]
          | some r => rcases r with ⟨env2, t2⟩; simp [encCp, encO]
      | _ =>
        simp only [encSp, encO]
        rw [hrev, ihR]
        cases D.runDs false fns n env1 ds.reverse with
        | none => simp [encCp, encO]
        | some r => rcases r with ⟨env2, t2⟩; simp [encCp, encO]
    exact ⟨hE, hS, hC, hR⟩

/-- **Simulation.** For every program of the model and every amount of fuel, running the
lowered program gives the same printed values as the direct meaning (deferred statements
run while an error leaves a scope), and its outcome is the lowered form of the direct
outcome: a `return v` of `main` is returned as is, and an error that leaves `main`
appears as a returned error result. -/
theorem simulation (p : Prog) (fuel : Nat) :
    T.run (lowerProg p) fuel =
      (encO [] false (D.run false p fuel).1, (D.run false p fuel).2) := by
  have h := (sim_all p.fns fuel).2.2.1 [] false Env.empty p.main
  simp only [T.run, lowerProg, D.run, h]
  rcases D.scope false p.fns fuel Env.empty p.main with ⟨o, env1, t⟩
  rfl

end Slang.Errors

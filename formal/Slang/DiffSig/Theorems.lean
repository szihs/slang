import Slang.DiffSig.Core
/-
General facts about the model in `Slang.DiffSig.Core`. Each theorem is quantified over all
types, parameters or signatures of the model; none is a list of computed examples. What a theorem
says about the compiler depends on a run that connects the model to it (`tools/diffsig_diff.py`).
-/
namespace Slang.DiffSig

/-! ## `fwd_diff` -/

/-- guide:920: `fwd_diff(f)` has the same parameter directions as `f`, in the same order. -/
theorem fwd_dirs (s : Sig) : (fwdSig s).params.map Param.dir = s.params.map Param.dir := by
  simp only [fwdSig, List.map_map]
  apply List.map_congr_left
  intro p _
  simp only [Function.comp, fwdParam]
  split <;> rfl

theorem fwd_length (s : Sig) : (fwdSig s).params.length = s.params.length := by
  simp [fwdSig]

/-- A `no_diff` parameter is unchanged by `fwd_diff` (guide:683, :696). -/
theorem fwd_nodiff (p : Param) (h : p.noDiff = true) : fwdParam p = p := by
  simp [fwdParam, Param.kind, h]

/-- A `no_diff` parameter keeps its type in `bwd_diff`; it is dropped exactly when it is `out`,
and an `inout` one becomes `in` (guide:684, :697, :952-954). -/
theorem bwd_nodiff (p : Param) (h : p.noDiff = true) :
    bwdParam p = (match p.dir with
                  | .out => none
                  | .inout => some { p with dir := .inn }
                  | _ => some p) := by
  have hk : p.kind = .nd := by simp [Param.kind, h]
  unfold bwdParam
  rw [hk]
  cases hd : p.dir <;> simp

theorem bwd_nodiff_type (p : Param) (h : p.noDiff = true) :
    (bwdParam p).map Param.ty = (if p.dir = .out then none else some p.ty) := by
  rw [bwd_nodiff p h]
  cases hd : p.dir <;> simp

/-! ## `bwd_diff` -/

theorem bwd_void (s : Sig) : (bwdSig s).ret = .void := rfl

/-- The only parameters `bwd_diff` removes are the non-differentiable `out` ones. -/
theorem bwdParam_none_iff (p : Param) : bwdParam p = none ↔ (p.kind = .nd ∧ p.dir = .out) := by
  unfold bwdParam
  cases hk : p.kind <;> cases hd : p.dir <;> simp

def dropped (p : Param) : Bool := p.kind == .nd && p.dir == .out

theorem filterMap_length (ps : List Param) :
    (ps.filterMap bwdParam).length = (ps.filter (fun p => !dropped p)).length := by
  induction ps with
  | nil => rfl
  | cons p ps ih =>
    by_cases hp : dropped p = true
    · have : bwdParam p = none := by
        rw [bwdParam_none_iff]; simp [dropped] at hp; exact hp
      simp [this, hp, ih]
    · have : bwdParam p ≠ none := by
        intro h; rw [bwdParam_none_iff] at h; apply hp; simp [dropped, h.1, h.2]
      obtain ⟨q, hq⟩ := Option.ne_none_iff_exists'.mp this
      simp [hq, hp, ih]

/-- The number of parameters of `bwd_diff(f)`: one per parameter of `f` except the
non-differentiable `out` ones, plus one for a differentiable result (guide:946-955). -/
theorem bwd_length (s : Sig) :
    (bwdSig s).params.length
      = (s.params.filter (fun p => !dropped p)).length + (if s.retDiff then 1 else 0) := by
  simp only [bwdSig, List.length_append, filterMap_length, dResultParam]
  split <;> simp

/-- Without non-differentiable `out` parameters, `bwd_diff(f)` has exactly one parameter per
parameter of `f`, plus one for a differentiable result. -/
theorem bwd_length_one_per_param (s : Sig) (h : ∀ p ∈ s.params, dropped p = false) :
    (bwdSig s).params.length = s.params.length + (if s.retDiff then 1 else 0) := by
  rw [bwd_length]
  congr 1
  rw [List.filter_eq_self.mpr]
  intro p hp; simp [h p hp]

/-- The direction table of guide:947-949 for a differentiable value parameter. -/
theorem bwd_val_table (p : Param) (h : p.kind = .val) :
    (p.dir = .inn → bwdParam p = some { p with dir := .inout, ty := .pair p.ty }) ∧
    (p.dir = .out → bwdParam p = some { p with dir := .inn, ty := diffOf p.ty }) ∧
    (p.dir = .inout → bwdParam p = some { p with ty := .pair p.ty }) := by
  refine ⟨?_, ?_, ?_⟩ <;> intro hd <;> simp [bwdParam, h, hd]

/-- The last parameter of `bwd_diff(f)` for a differentiable result `R` is `in R.Differential`. -/
theorem bwd_last (s : Sig) (h : s.retDiff = true) :
    (bwdSig s).params.getLast? = some { dir := .inn, noDiff := false, ty := diffOf s.ret } := by
  simp [bwdSig, dResultParam, h]

/-! ## Pairs and differentials -/

theorem isDiff_pair (t : Ty) : isDiff (.pair t) = isDiff t := rfl
theorem diffOf_pair (t : Ty) : diffOf (.pair t) = .pair (diffOf t) := rfl

/-- A concrete type (no generic parameter) whose hand-written differentials satisfy
core:548-561 (`T.Differential.Differential == T.Differential`, and `T.Differential` is
differentiable). -/
def Concrete : Ty → Prop
  | .arr t _ => Concrete t
  | .custom _ d => diffOf d = d ∧ isDiff d = true
  | .gen _ _ => False
  | .assoc _ => False
  | .pair t => Concrete t
  | .ptrPair t => Concrete t
  | .tuple ts => ConcreteAll ts
  | .opt t => Concrete t
  | _ => True
where ConcreteAll : List Ty → Prop
  | [] => True
  | t :: ts => Concrete t ∧ ConcreteAll ts

theorem diffOf_strct (n : String) (c : Bool) (fs : List (Bool × Ty)) :
    diffOf (.strct n c fs)
      = if selfDiffFields fs then .strct n c fs else .synth (n ++ ".Differential") (keptDiffs fs) := by
  rw [diffOf]

theorem fwd_retDiff (s : Sig) : (fwdSig s).retDiff = s.retDiff := by
  unfold Sig.retDiff fwdSig fwdRet Sig.retDiff
  cases h1 : s.retNoDiff <;> cases h2 : isDiff s.ret <;> simp [h2, isDiff_pair]

mutual
/-- `Differential` is idempotent on concrete types: `T.Differential.Differential` is
`T.Differential` (core:548-561). -/
theorem diffOf_idem : (t : Ty) → Concrete t → diffOf (diffOf t) = diffOf t
  | .scalar _, _ => rfl
  | .vec _ _, _ => rfl
  | .mat _ _ _, _ => rfl
  | .arr t n, h => by
      show Ty.arr (diffOf (diffOf t)) n = Ty.arr (diffOf t) n
      rw [diffOf_idem t h]
  | .strct n c fs, _ => by
      cases hs : selfDiffFields fs
      · rw [diffOf_strct, hs]; rfl
      · rw [diffOf_strct, hs, if_pos rfl, diffOf_strct, hs, if_pos rfl]
  | .custom _ d, h => h.1
  | .gen _ _, h => h.elim
  | .assoc _, h => h.elim
  | .pair t, h => by
      show Ty.pair (diffOf (diffOf t)) = Ty.pair (diffOf t)
      rw [diffOf_idem t h]
  | .ptr _, _ => rfl
  | .ptrPair t, h => by
      show Ty.ptrPair (diffOf (diffOf t)) = Ty.ptrPair (diffOf t)
      rw [diffOf_idem t h]
  | .tuple ts, h => by
      show Ty.tuple (diffAll (diffAll ts)) = Ty.tuple (diffAll ts)
      rw [diffAll_idem ts h]
  | .opt t, h => by
      show Ty.opt (diffOf (diffOf t)) = Ty.opt (diffOf t)
      rw [diffOf_idem t h]
  | .synth _ _, _ => rfl
  | .void, _ => rfl
theorem diffAll_idem : (ts : List Ty) → Concrete.ConcreteAll ts → diffAll (diffAll ts) = diffAll ts
  | [], _ => rfl
  | t :: ts, h => by
      show diffOf (diffOf t) :: diffAll (diffAll ts) = diffOf t :: diffAll ts
      rw [diffOf_idem t h.1, diffAll_idem ts h.2]
end

/-! ## Higher order -/

/-- guide:885-891: `fwd_diff(fwd_diff(f))` turns a differentiable value parameter `T` into
`DifferentialPair<DifferentialPair<T>>`, with the same direction. -/
theorem fwd_fwd_val (p : Param) (h : p.kind = .val) :
    fwdParam (fwdParam p) = { p with ty := .pair (.pair p.ty) } := by
  have h1 : fwdParam p = { p with ty := .pair p.ty } := by simp [fwdParam, h]
  have hnd : p.noDiff = false := by
    unfold Param.kind at h; cases hn : p.noDiff <;> simp_all
  have hd : isDiff p.ty = true := by
    unfold Param.kind at h; simp [hnd] at h; split at h <;> simp_all
  rw [h1]
  simp [fwdParam, Param.kind, hnd, isDiff_pair, hd]

theorem fwd_fwd_ret (s : Sig) (h : s.retDiff = true) : (fwdSig (fwdSig s)).ret = .pair (.pair s.ret) := by
  have h2 : (fwdSig s).retDiff = true := by rw [fwd_retDiff]; exact h
  have e1 : (fwdSig s).ret = .pair s.ret := by simp [fwdSig, fwdRet, h]
  show fwdRet (fwdSig s) = _
  simp [fwdRet, h2, e1]

/-- guide:885: `bwd_diff(fwd_diff(f))` takes a differentiable `in` parameter `T` as
`inout DifferentialPair<DifferentialPair<T>>`. -/
theorem bwd_fwd_val_in (p : Param) (h : p.kind = .val) (hd : p.dir = .inn) :
    bwdParam (fwdParam p) = some { p with dir := .inout, ty := .pair (.pair p.ty) } := by
  have h1 : fwdParam p = { p with ty := .pair p.ty } := by simp [fwdParam, h]
  have hk : (fwdParam p).kind = .val := by
    have hnd : p.noDiff = false := by
      unfold Param.kind at h; cases hn : p.noDiff <;> simp_all
    have hdf : isDiff p.ty = true := by
      unfold Param.kind at h; simp [hnd] at h; split at h <;> simp_all
    rw [h1]; simp [Param.kind, hnd, isDiff_pair, hdf]
  have := (bwd_val_table (fwdParam p) hk).1
  rw [h1] at this hk ⊢
  simpa [hd] using this (by simp [hd])

/-- The result derivative of `bwd_diff(fwd_diff(f))` is `DifferentialPair<R.Differential>`. -/
theorem bwd_fwd_dresult (s : Sig) (h : s.retDiff = true) :
    (bwdSig (fwdSig s)).params.getLast? = some { dir := .inn, noDiff := false, ty := .pair (diffOf s.ret) } := by
  have h2 : (fwdSig s).retDiff = true := by rw [fwd_retDiff]; exact h
  rw [bwd_last _ h2]
  simp [fwdSig, fwdRet, h, diffOf_pair]

/-- guide:885, :902: a chain of transforms is allowed iff every transform but the outermost is
`fwd_diff`. -/
theorem chainOK_iff (ms : List Mode) (m : Mode) : chainOK (ms ++ [m]) = ms.all (· == .fwd) := by
  induction ms with
  | nil => rfl
  | cons a ms ih =>
    cases a with
    | fwd =>
      cases ms with
      | nil => rfl
      | cons b ms' => simp [chainOK] at *; exact ih
    | bwd =>
      cases ms with
      | nil => rfl
      | cons b ms' => simp [chainOK]

end Slang.DiffSig

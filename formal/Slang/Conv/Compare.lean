/-
The full overload-candidate comparator, `SemanticsVisitor::CompareOverloadCandidates`
(source/slang/semantic-checking/slang-check-overload.cpp:2284-2417), including
`CompareLookupResultItems` (:1922-2165), `compareOverloadCandidateSpecificity` (:2167-2197),
`getOverloadRank` (:2199-2206), `getExportRank` (:2208-2215) and `getScopeRank` (:2217-2282),
over an abstract description of each candidate. Both candidates are assumed Applicable (the
status rule at :2287-2288 is a plain integer comparison).

Not modelled: aggregate inheritance (:2081-2096), subscript accessor sets (:2098-2138) and
synthesized constructors (:2026-2041).
-/
namespace Slang.Conv.Compare

structure Cand where
  cost : Nat := 0
  ireq : Bool := false          -- interface requirement (:1964)
  ext : Bool := false           -- declared in an extension (:1938-1949)
  ffext : Bool := false         -- free-form `extension<T:I> T` (:1941)
  extGeneric : Bool := false    -- parent extension is generic (:2048)
  gen : Bool := false           -- generic callable (:1979-1985, :2183)
  extern_ : Bool := false       -- `extern` (:1933)
  export_ : Bool := false       -- `export` (:2212)
  sig : Nat := 0                -- signature identity for `doFunctionSignaturesMatch` (:2001)
  implicitConv : Bool := false  -- `ImplicitConversionModifier` (:2354-2359)
  parent : Nat := 0             -- parent declaration identity (:2078)
  ifaceLevel : Nat := 0         -- for two requirements: deeper = more derived (:2063-2075)
  synth : Bool := false         -- effectively synthesized (:2143-2150)
  flavorGen : Bool := false     -- `Flavor::Generic`/`UnspecializedGeneric` (:2397-2403)
  scope : Option Nat := some 0  -- distance to the reference site, none = not found (:2240-2281)
  rank : Int := 0               -- `[OverloadRank]` (:2199-2206)
  deriving DecidableEq, Repr

def b2i (b : Bool) : Int := if b then 1 else 0

/-- `CompareLookupResultItems`, :1922-2165. Negative means `l` is better. -/
def lookupCmp (l r : Cand) : Int :=
  -- :1964-1975 interface requirement loses, unless a free-form extension is involved
  if l.ireq ≠ r.ireq ∧ ¬ l.ffext ∧ ¬ r.ffext then b2i l.ireq - b2i r.ireq
  -- :1979-1985 any generic callable: stop
  else if l.gen ∨ r.gen then 0
  else
    -- :1994-2016 extern versus definition of the same function
    let same := if l.extern_ ≠ r.extern_ then l.sig = r.sig else true
    if same ∧ l.extern_ then (if r.extern_ then 0 else 1)
    else if same ∧ r.extern_ then -1
    -- :2020-2021 free-form extension loses
    else if l.ffext ≠ r.ffext then b2i l.ffext - b2i r.ffext
    -- :2024-2044 extension loses
    else if l.ext ≠ r.ext then b2i l.ext - b2i r.ext
    -- :2045-2054 both in extensions: generic extension loses
    else if l.ext ∧ l.extGeneric ≠ r.extGeneric then b2i l.extGeneric - b2i r.extGeneric
    -- :2063-2075 both requirements: more derived interface wins
    else if l.ireq ∧ r.ireq ∧ l.ifaceLevel ≠ r.ifaceLevel then
      (if l.ifaceLevel > r.ifaceLevel then -1 else 1)
    -- :2078-2079 same parent: tie
    else if l.parent = r.parent then 0
    -- :2143-2150 synthesized loses
    else if l.synth ≠ r.synth then b2i l.synth - b2i r.synth
    else 0

/-- `getScopeRank`, :2217-2282 (distance `none` stands for -1). -/
def scopeRank (l r : Cand) : Int :=
  match l.scope, r.scope with
  | some a, some b => if a = b then 0 else if a < b then -1 else 1
  | none, none => 0
  | none, some _ => 1
  | some _, none => -1

/-- `getExportRank(left, right)`, :2208-2215. Note: not antisymmetric. -/
def exportRank (l r : Cand) : Int :=
  if l.extern_ then (if r.export_ then -1 else 0) else 0

/-- `CompareOverloadCandidates`, :2284-2417, both candidates Applicable. -/
def cmp (l r : Cand) : Int :=
  if l.cost ≠ r.cost then (l.cost : Int) - r.cost                          -- :2305-2306
  else
    let d := lookupCmp l r                                                  -- :2348-2350
    if d ≠ 0 then d
    else if l.implicitConv ≠ r.implicitConv then b2i r.implicitConv - b2i l.implicitConv -- :2354-2359
    else if l.gen ≠ r.gen then b2i l.gen - b2i r.gen                        -- :2183-2186
    else
      let e := exportRank l r                                               -- :2367-2369
      if e ≠ 0 then e
      else if l.flavorGen ∨ r.flavorGen then 0                              -- :2397-2403
      else
        let s := scopeRank l r                                              -- :2405-2407
        if s ≠ 0 then s
        else r.rank - l.rank                                                -- :2410-2413

/-- `AddOverloadCandidateInner`, :2488-2569, with the integer comparator as in C++. -/
def addCand (F : List Cand) (c : Cand) : List Cand :=
  let F' := F.filter (fun b => !(decide (cmp c b < 0)))
  if F.any (fun b => decide (cmp c b > 0)) then F' else F' ++ [c]

def select (l : List Cand) : List Cand := l.foldl addCand []

/-! ### Counterexample: an `extern` declaration and an `export` definition with different
signatures and equal cost. `getExportRank(extern, export) = -1` but
`getExportRank(export, extern) = 0`, so the comparator is not antisymmetric. -/

def candExtern : Cand := { extern_ := true, sig := 1 }
def candExport : Cand := { export_ := true, sig := 2 }

theorem export_not_antisymmetric :
    cmp candExtern candExport = -1 ∧ cmp candExport candExtern = 0 := by decide

theorem export_order_dependent :
    select [candExtern, candExport] = [candExtern, candExport] ∧
    select [candExport, candExtern] = [candExtern] := by decide

/-! ### Without the export rule the comparator is antisymmetric on the whole feature space
(the remaining rules each compare the two candidates symmetrically). -/

def cmpNoExport (l r : Cand) : Int :=
  cmp { l with export_ := false } { r with export_ := false }

/-! ### Intransitivity, even with the export rule removed

(1) `extern` plus `[OverloadRank]`: `a` is a definition, `b` an `extern` declaration of the same
function with `[OverloadRank(1)]`, `c` a different overload of equal cost. The extern rule
(:1994-2016) makes `a` beat `b`; between `b` and `c` the extern rule does not apply (different
signatures) and the rank makes `b` beat `c`; `a` and `c` tie. Realized on slangc (see report). -/

def ovA : Cand := { sig := 1 }
def ovB : Cand := { extern_ := true, sig := 1, rank := 1 }
def ovC : Cand := { sig := 2 }

theorem extern_rank_intransitive :
    cmpNoExport ovA ovB < 0 ∧ cmpNoExport ovB ovC < 0 ∧ cmpNoExport ovA ovC = 0 := by decide

theorem extern_rank_order_dependent :
    select [ovA, ovB, ovC] = [ovA, ovC] ∧ select [ovC, ovB, ovA] = [ovA] := by decide

/-- (2) A 3-cycle: a generic candidate `g`, an interface requirement `i`, and a member of a
free-form extension `f`. `g` beats `i` (requirement loses, :1966-1974); `i` beats `f`
(the requirement rule is skipped for free-form extensions, then free-form loses, :2020-2021);
`f` beats `g` (lookup comparison stops at the generic, :1981-1985, then non-generic wins,
:2185-2186). Model only: I could not build the generic, non-free-form, non-requirement
member that lookup would return beside the other two (`extension IFoo` is rejected, E30852). -/
def cyG : Cand := { gen := true }
def cyI : Cand := { ireq := true }
def cyF : Cand := { ext := true, ffext := true, extGeneric := true }

theorem requirement_cycle :
    cmp cyG cyI < 0 ∧ cmp cyI cyF < 0 ∧ cmp cyF cyG < 0 := by decide

theorem requirement_cycle_order_dependent :
    select [cyG, cyI, cyF] = [cyF] ∧ select [cyF, cyI, cyG] = [cyG] := by decide

/-- (3) A 3-cycle through `ImplicitConversionModifier` (:2354-2359), which is consulted after
the lookup comparison but before the generic rule: plain `a`, extension member `b` with the
modifier, generic `c` with the modifier. Model only (a slangi attempt with constructors
always picked the plain constructor). -/
def icA : Cand := {}
def icB : Cand := { ext := true, implicitConv := true }
def icC : Cand := { gen := true, implicitConv := true }

theorem implicit_conversion_cycle :
    cmp icA icB < 0 ∧ cmp icB icC < 0 ∧ cmp icC icA < 0 := by decide

end Slang.Conv.Compare

/-
Smallest counterexamples, checked by `decide`, where the transcribed compiler
behaviour differs from the documented meaning or from an algebraic law.

Universe: two targets, one stage, two features.
  atom 0 = target `h` (think `hlsl`)     atom 1 = target `g` (think `glsl`)
  atom 2 = stage `c` (think `compute`)
  atom 3 = feature `A` (think `hlsl_nvapi`)
  atom 4 = feature `B` (think `ser_hlsl_native`)
Masks: {0,2,3} = 13, {0,2,4} = 21, {0,2,3,4} = 29, {1,2,3} = 14.
Which real capability names hit each case, and the slangc runs, are in the
test report; the Lean side only shows the shape.
-/
import Slang.Capability.Mask
import Slang.Capability.Intended
import Slang.Capability.Runtime
import Slang.Capability.Generator
import Slang.Capability.Theorems

namespace Slang.Capability.Counterexamples

open Slang.Capability Slang.Capability.Runtime

def K : Keys 2 1 where
  tAtom t := t.val
  sAtom _ := 2
  tClos t := Mask.atom t.val
  sClos _ := Mask.atom 2

theorem K_closures : ClosuresHaveKey K := ⟨by decide, by decide⟩

/-- The target {h, c, A}: one target, one stage, closed. -/
theorem P_wellFormed : WellFormed K 13 0 0 :=
  ⟨by decide, by decide, by decide, by decide⟩

/-! ## C1. Alternatives on one (target, stage) become their union

`CapabilitySet(name)` adds each canonical conjunction with `addConjunction`;
two that land on (h, c) are stored as one set (`addNewSet`). -/

theorem c1_intended : Intended.sat 13 [13, 21] := by decide

theorem c1_runtime_stores_union : RSet.decode (RSet.ofAlts K [13, 21]) = [29] := by decide

theorem c1_runtime_rejects : ¬ Intended.sat 13 (RSet.decode (RSet.ofAlts K [13, 21])) := by
  decide

/-- The same, read off the general theorem: two alternatives landed on (h, c). -/
example : (group K [13, 21] 0 0).length = 2 := by decide

/-! ## C2. Several `[require]` attributes: `unionWith`

slang-check-decl.cpp:23532-23533 and slang-check-modifier.cpp:2486 combine
the `[require]` attributes of one declaration with `CapabilitySet::unionWith`,
which also unites sets on one (target, stage). -/

theorem c2_union_merges :
    RSet.decode (RSet.unionWith (RSet.ofAlts K [13]) (RSet.ofAlts K [21])) = [29] := by decide

theorem c2_intended_or : Intended.sat 13 (Intended.or [13] [21]) := by decide

theorem c2_runtime_rejects :
    ¬ Intended.sat 13 (RSet.decode (RSet.unionWith (RSet.ofAlts K [13]) (RSet.ofAlts K [21]))) := by
  decide

/-! ## C3. `unionWith` with an invalid left side stays invalid

cpp:831-832 returns `this` unchanged when either side is invalid. As a
disjunction, an unsatisfiable alternative should vanish: `⊥ | R = R`. -/

theorem c3_invalid_absorbs :
    RSet.unionWith RSet.invalid (RSet.ofAlts K [13]) = (RSet.invalid : RSet 2 1) := by decide

theorem c3_not_commutative :
    RSet.decode (RSet.unionWith (RSet.ofAlts K [13]) RSet.invalid) = [13] ∧
    RSet.decode (RSet.unionWith RSet.invalid (RSet.ofAlts K [13])) = [] := by decide

/-! ## C4. Warning 41012 on a target that meets one alternative

The target offers {h, c, A}; the entry point requires `A | B` on (h, c). The
documented meaning is met; the transcribed check warns. -/

theorem c4_warns : warns41012 (RSet.ofAlts K [13]) (RSet.ofAlts K [13, 21]) = true := by decide

theorem c4_should_not : Intended.sat 13 [13, 21] := by decide

/-! ## C5. `implies` versus `join`

The law `A.implies(B) ↔ join(A, B) = A` fails in both directions. -/

/-- `A` covers (h, c) and (g, c); `B` only (h, c). `A.implies(B)` holds but the
join keeps only the shared key. -/
theorem c5a :
    RSet.implies (RSet.ofAlts K [13, 14]) (RSet.ofAlts K [13]) = true ∧
    (RSet.join (RSet.ofAlts K [13, 14]) (RSet.ofAlts K [13])).get 1 0 = none ∧
    (RSet.ofAlts K [13, 14]).get 1 0 = some 14 := by decide

/-- `A` covers (h, c); `B` covers (h, c) and (g, c). The join is `A`, but
`A.implies(B)` is false, although every target satisfying `A` satisfies `B`
in the documented reading. -/
theorem c5b :
    RSet.join (RSet.ofAlts K [13]) (RSet.ofAlts K [13, 14]) = RSet.ofAlts K [13] ∧
    RSet.implies (RSet.ofAlts K [13]) (RSet.ofAlts K [13, 14]) = false ∧
    Intended.entailsb [13] [13, 14] = true := by
  decide

/-! ## C6. The generator: `|` of two alternatives with the same keys

Generator universe: atoms as above; canonical representations
`A ↦ [{h, A}] = [9]`, `B ↦ [{h, B}] = [17]`. -/

def GA : Generator.Atoms where
  groups := [[0, 1], [2]]
  targets := [0, 1]
  stages := [2]

def canon : Nat → List Mask
  | 3 => [9]
  | 4 => [17]
  | _ => []

/-- `alias X = A | B;` is expanded to the single conjunction {h, A, B}. -/
theorem c6_alias_or : Generator.canonical GA canon none [[3], [4]] = [25] := by decide

theorem c6_intended : Generator.intendedCanonical GA canon none [[3], [4]] = [9, 17] := by decide

/-- The generator has an error for exactly this shape, 20005
"unioning ('|') capability sets which have incompatible atoms but compatible
'key atoms'", but it is raised only from `addConjunction`, the `+` path. -/
theorem c6_guard_on_plus_path : (Generator.addConjunction GA [9] 17).2 = true := by decide

/-- `alias Y = A | A + B;` keeps the larger alternative {h, A, B}; the
documented reading is `A`. -/
theorem c6_absorbs_wrong_way : Generator.canonical GA canon none [[3], [3, 4]] = [25] := by decide

theorem c6_absorbs_intended :
    Intended.entailsb (Generator.intendedCanonical GA canon none [[3], [3, 4]]) [9] = true ∧
    Intended.entailsb [9] (Generator.intendedCanonical GA canon none [[3], [3, 4]]) = true := by
  decide


/-! ## C7. `|` merges into the FIRST conjunction that shares keys only

`inclusiveJoinConjunction` returns after queuing the union with the first
`d` that shares keys with `c` (capability-generator-main.cpp:805-816). A
stage-less `c` shares keys with every stage of its target, but is merged into
one of them. Universe: target 0, stages 2 (any-hit) and 3 (closest-hit),
feature 5. `X = [{0,2}, {0,3}]`, `L = [{0,5}]` (no stage). This is the shape of
`raytracing_lss = raytracing_anyhit_closesthit | spvRayTracingLinearSweptSpheresGeometryNV`. -/

def GA7 : Generator.Atoms where
  groups := [[0, 1], [2, 3]]
  targets := [0, 1]
  stages := [2, 3]

def canon7 : Nat → List Mask
  | 6 => [5, 9]      -- X: {0,2}, {0,3}
  | 5 => [33]        -- L: {0,5}
  | _ => []

/-- Generator: any-hit gets the feature, closest-hit does not. -/
theorem c7_generator : Generator.canonical GA7 canon7 none [[6], [5]] = [9, 37] := by decide

/-- Documented (user guide) reading: three alternatives, no feature needed
in either stage. -/
theorem c7_user_guide : Generator.intendedCanonical GA7 canon7 none [[6], [5]] = [5, 9, 33] := by
  decide

/-- Capdef-header reading: the feature joins both stages. -/
theorem c7_header : Generator.headerOr GA7 [5, 9] [33] = [37, 41] := by decide

end Slang.Capability.Counterexamples

/-
Transcription of the run-time capability set, source/slang/slang-capability.h
and source/slang/slang-capability.cpp at commit 986e2f3d82.

Representation (slang-capability.h:73-152, 446):
  CapabilitySet      = Dictionary<target atom, CapabilityTargetSet>
  CapabilityTargetSet = Dictionary<stage atom, CapabilityStageSet>
  CapabilityStageSet  = std::optional<CapabilityAtomSet>      -- ONE atom set
An invalid set is the dictionary holding the single key `CapabilityAtom::Invalid`
with no stages (`makeInvalid`, slang-capability.cpp:576-582).

Modelling choices (stated, not hidden):
* We flatten the two dictionaries into one function from (target, stage) to an
  optional atom set. The C++ code never keeps a target with no stages: every
  insertion goes through `addConjunction`, which always adds a stage
  (cpp:514-516), and `tryJoin` reports a target whose stages were all removed
  so that `join` deletes it (cpp:1063-1064, 1195-1198). Under that invariant
  "target absent" and "target present with no stages" are the same, and the
  flat form loses nothing for the operations modelled here.
* `atomSet` is an `std::optional`, but every stage set the code creates holds a
  value (`addNewSet`, slang-capability.h:87-93; `unionWith`, cpp:793-796). We
  model it as always present.
* Targets are `Fin T`, stages `Fin S`. `Keys` gives each its atom index and the
  first canonical conjunction of that atom, which `addConjunction` adds when it
  expands a conjunction without a target or stage (cpp:455-474). We assume, as
  in the generated tables, that target atom indices increase with the `Fin`
  index (so "first target atom in the set" is `List.find?` over `finRange`),
  that a target's closure contains no stage atom, and a stage's closure no
  target atom.
* `CapabilitySetVal` (the frozen AST form, cpp:1870-2345) has its own copies of
  `join`, `implies` and `isIncompatibleWith`. They are not modelled.
-/
import Slang.Capability.Mask

namespace Slang.Capability.Runtime

open Mask

structure Keys (T S : Nat) where
  tAtom : Fin T → Nat
  sAtom : Fin S → Nat
  tClos : Fin T → Mask
  sClos : Fin S → Mask

variable {T S : Nat}

/-- `getTargetAtomInSet` (cpp:424-433): the first target atom in the set. -/
def targetOf (K : Keys T S) (m : Mask) : Option (Fin T) :=
  (List.finRange T).find? (fun t => m.testBit (K.tAtom t))

/-- `getStageAtomInSet` (cpp:435-444). -/
def stageOf (K : Keys T S) (m : Mask) : Option (Fin S) :=
  (List.finRange S).find? (fun s => m.testBit (K.sAtom s))

inductive RSet (T S : Nat) where
  | invalid
  | sets (f : Fin T → Fin S → Option Mask)

namespace RSet

/-- `CapabilitySet()` / `makeEmpty` (cpp:543, 571-574). -/
def empty : RSet T S := sets fun _ _ => none

def allNone (f : Fin T → Fin S → Option Mask) : Bool :=
  (List.finRange T).all fun t => (List.finRange S).all fun s => (f t s).isNone

/-- `isEmpty` (cpp:589-592): no target key. -/
def isEmpty : RSet T S → Bool
  | invalid => false
  | sets f => allNone f

/-- `isInvalid` (cpp:594-597). -/
def isInvalid : RSet T S → Bool
  | invalid => true
  | sets _ => false

/-- The atom set stored at (t, s), if any. `invalid` stores none: its only
target key is `Invalid`, which has no stages. -/
def get : RSet T S → Fin T → Fin S → Option Mask
  | invalid, _, _ => none
  | sets f, t, s => f t s

/-! ### Building a set from alternatives -/

/-- Whether `addConjunction(a, Invalid, Invalid)` puts something at (t, s):
the conjunction's own target and stage if it has them, every target / every
stage otherwise (cpp:482-513). -/
def lands (K : Keys T S) (a : Mask) (t : Fin T) (s : Fin S) : Bool :=
  (match targetOf K a with | none => true | some t' => t' == t) &&
  (match stageOf K a with | none => true | some s' => s' == s)

/-- What `addConjunction` stores at (t, s): the conjunction plus the first
canonical conjunction of the target / stage it was expanded with
(cpp:458-460). -/
def expand (K : Keys T S) (a : Mask) (t : Fin T) (s : Fin S) : Mask :=
  a ||| (if targetOf K a = none then K.tClos t else 0)
    ||| (if stageOf K a = none then K.sClos s else 0)

/-- `addConjunction(conjunction, Invalid, Invalid)` (cpp:477-517) with the two
permutation loops (cpp:446-475) written pointwise. The store at the end is
`addNewSet` (slang-capability.h:87-93): if the stage already holds a set, the
new conjunction is added into it with `UIntSet::add`, which is bitwise or
(source/core/slang-uint-set.h:294-302). Two alternatives that land on the same
target and stage therefore become one set, their union. -/
def addConj (K : Keys T S) : RSet T S → Mask → RSet T S
  | invalid, _ => invalid
  | sets f, a => sets fun t s =>
      if lands K a t s then
        some (match f t s with
          | none => expand K a t s
          | some o => o ||| expand K a t s)
      else f t s

/-- `CapabilitySet(CapabilityName)` (cpp:559-563) via `addUnexpandedCapabilites`
(cpp:519-524): add each conjunction of the canonical representation in turn. -/
def ofAlts (K : Keys T S) (R : List Mask) : RSet T S := R.foldl (addConj K) empty

/-! ### Operations -/

/-- `CapabilitySet::join` (cpp:1174-1203), with `CapabilityTargetSet::tryJoin`
(cpp:1050-1070) and `CapabilityStageSet::tryJoin` (cpp:996-1007). A (target,
stage) survives only if both sides have it; its atoms are the union
(`atomSet->add`, cpp:1004). If nothing survives the result is invalid
(cpp:1200-1201). -/
def join (a b : RSet T S) : RSet T S :=
    if a.isEmpty || b.isInvalid then b
    else if a.isInvalid then a
    else if b.isEmpty then a
    else
      let f : Fin T → Fin S → Option Mask := fun t s =>
        match a.get t s, b.get t s with
        | some x, some y => some (x ||| y)
        | _, _ => none
      if allNone f then invalid else sets f

/-- `CapabilitySet::unionWith` (cpp:829-842) with
`CapabilityTargetSet::unionWith` (cpp:786-798): every (target, stage) of
either side; where both have one, the atom sets are united. If either side is
invalid, `this` is returned unchanged (cpp:831-832). -/
def unionWith (a b : RSet T S) : RSet T S :=
    if a.isInvalid || b.isInvalid then a
    else sets fun t s =>
      match a.get t s, b.get t s with
      | some x, some y => some (x ||| y)
      | some x, none => some x
      | none, some y => some y
      | none, none => none

/-- `CapabilitySet::implies(other)` = `_implies(other, ImpliesFlags::None)`
(cpp:677-771): every (target, stage) of `other` is in `this` with a superset
of its atoms. An invalid `other` holds the key `Invalid` with no stages, so
only a `this` that also holds `Invalid` (i.e. is invalid) passes the target
loop (cpp:706-719). -/
def implies (a b : RSet T S) : Bool :=
    if b.isEmpty then true
    else if a.isEmpty then false
    else match a, b with
      | invalid, invalid => true
      | invalid, sets _ => false
      | sets _, invalid => false
      | sets f, sets g =>
        (List.finRange T).all fun t => (List.finRange S).all fun s =>
          match g t s, f t s with
          | none, _ => true
          | some _, none => false
          | some y, some x => subb y x

/-- `atLeastOneSetImpliedInOther` = `_implies(other, OnlyRequireASingleValidImply)`
(cpp:773-777, 677-765): true iff some (target, stage) of `other` is in `this`
with a superset of its atoms. -/
def atLeastOne (a b : RSet T S) : Bool :=
    if b.isEmpty then true
    else if a.isEmpty then false
    else (List.finRange T).any fun t => (List.finRange S).any fun s =>
      match b.get t s, a.get t s with
      | some y, some x => subb y x
      | _, _ => false

/-- `isIncompatibleWith(CapabilitySet)` (cpp:618-643): neither side empty and
no (target, stage) key in common. Atoms other than target and stage play no
part. -/
def isIncompatibleWith (a b : RSet T S) : Bool :=
    if a.isEmpty then false
    else if b.isEmpty then false
    else match a, b with
      | invalid, _ => true
      | _, invalid => true
      | sets f, sets g =>
        !((List.finRange T).any fun t => (List.finRange S).any fun s =>
          (f t s).isSome && (g t s).isSome)

/-- Reading a run-time set as a requirement (a list of alternatives):
an empty set requires nothing (one empty alternative; `checkCapabilityRequirement`
treats an empty `required` as met, cpp:1471-1475); an invalid set has no
alternative; otherwise one alternative per stored (target, stage). -/
def decode : RSet T S → List Mask
  | invalid => []
  | sets f =>
    if allNone f then [0]
    else (List.finRange T).flatMap fun t => (List.finRange S).filterMap fun s => f t s

end RSet

/-! ### Warning 41012

source/slang/semantic-checking/slang-check-shader.cpp:2013-2050: when a profile
or capability was requested, the entry point's inferred requirement is
compared with the target's capabilities `targetCaps` (already joined with the
stage, cpp:1910). The warning fires when no (target, stage) of the
requirement is contained in `targetCaps` (`atLeastOneSetImpliedInOther ==
NotImplied`). The atoms it lists are the first stored set of
`targetCaps.join(required)` minus the first stored set of `targetCaps`
(cpp:2017-2029). We model the condition only, on the branch where the two are
compatible (cpp:1911 takes the other branch). -/
def warns41012 (targetCaps required : RSet T S) : Bool :=
  !(RSet.atLeastOne targetCaps required)

end Slang.Capability.Runtime

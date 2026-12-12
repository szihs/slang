/-
Transcription of the build-time expansion in
tools/slang-capability-generator/capability-generator-main.cpp (commit
986e2f3d82), which turns every `def` / `alias` of slang-capabilities.capdef
into its canonical representation: a list of conjunctions of atoms.

A conjunction (`CapabilityConjunction`, :612-708, a `HashSet<CapabilityDef*>`)
is a `Mask`; a disjunction (`CapabilityDisjunction`, :710-888) is a list of
masks.

Modelling choices:
* Key atoms. `shareTargetAndStageAtom` (:658-678) asks each conjunction for
  its target and stage key atom through `keyAtomsPresent`. The conjunctions it
  sees are unions of canonical representations, which always contain the key
  atoms themselves, so we read the key atom off the mask (`keyOf`). When a
  conjunction holds two key atoms of one keyhole it is impossible and is
  dropped before this question is asked.
* List order is kept exactly: `fastRemoveAt` (move the last element into the
  hole, core/slang-list.h) is `fastRemoveAt` below, and `removeImplied`
  (:767-791) is transcribed loop for loop. The order of a disjunction decides
  which conjunction `inclusiveJoinConjunction` picks first, so it can change
  the result. The final list is sorted by `canonicalize` (:862-887).
* Diagnostics are modelled only as "an error was reported": 20005
  (`unionWithSameKeyAtomButNotSubset`, from `addConjunction`) and 20006
  (`invalidJoinInGenerator`, from `joinWith`). The `...D` functions return
  that flag; the plain functions are their first projections.
-/
import Slang.Capability.Mask
import Slang.Capability.Intended

namespace Slang.Capability.Generator

open Mask

/-- What the generator needs to know about the atoms: the groups of key atoms
per keyhole (for `isImpossible`), and the target and stage key atoms. -/
structure Atoms where
  groups : Intended.Groups
  targets : List Nat
  stages : List Nat

def keyOf (keys : List Nat) (m : Mask) : Option Nat := keys.find? (fun i => m.testBit i)

/-- `isImpossible` (:680-707): two different atoms with the same abstract base. -/
def impossible (A : Atoms) (m : Mask) : Bool := !(decide (Intended.compatible A.groups m))

/-- `shareTargetAndStageAtom` (:658-678): targets equal or one missing, and
stages equal or one missing. -/
def shareKeys (A : Atoms) (a b : Mask) : Bool :=
  (match keyOf A.targets a, keyOf A.targets b with
    | some x, some y => x == y
    | _, _ => true) &&
  (match keyOf A.stages a, keyOf A.stages b with
    | some x, some y => x == y
    | _, _ => true)

/-- `List::fastRemoveAt` (core/slang-list.h): the last element moves into
position `i`, then the list shrinks by one. -/
def fastRemoveAt (l : List Mask) (i : Nat) : List Mask :=
  match l.getLast? with
  | none => l
  | some x => (l.set i x).dropLast

/-- The C++ idiom `for (i = 0; i < n;) if (p(l[i])) l.fastRemoveAt(i); else i++;`
(:723-733). Each step either removes an element or advances `i`, so
`l.length` steps are enough; `fuel` counts them. -/
def fastRemoveWhere (p : Mask → Bool) (l : List Mask) : List Mask :=
  go l.length 0 l
where
  go : Nat → Nat → List Mask → List Mask
    | 0, _, l => l
    | fuel + 1, i, l =>
      if h : i < l.length then
        if p l[i] then go fuel i (fastRemoveAt l i) else go fuel (i + 1) l
      else l

/-- `CapabilityDisjunction::addConjunction` (:714-766). Note the direction of
`implies` (:633-641): `c.implies(d)` holds when `c` has every atom of `d`, so
the generator keeps the conjunction with MORE atoms and drops the smaller one.
Returns the new list and whether diagnostic 20005 is emitted. -/
def addConjunction (A : Atoms) (D : List Mask) (c : Mask) : List Mask × Bool :=
  if impossible A c then (D, false)
  else if D.any (fun d => subb d c) then
    (fastRemoveWhere (fun d => subb d c) D ++ [c], false)
  else
    -- second loop: stop at the first `d` that implies `c`; diagnose (once) a
    -- `d` before it that shares keys with `c`.
    let rec go : List Mask → Bool → List Mask × Bool
      | [], diag => (D ++ [c], diag)
      | d :: rest, diag =>
        if subb c d then (D, diag)
        else go rest (diag || shareKeys A d c)
    go D false

/-- `CapabilityDisjunction::joinWith` (:825-860): cross product through
`addConjunction`. The flag is true when 20005 or 20006 was reported. -/
def joinWithD (A : Atoms) (D E : List Mask) : List Mask × Bool :=
  if D.isEmpty then (E, false)
  else if E.isEmpty then (D, false)
  else
    let r := D.foldl (fun acc a => E.foldl (fun acc' b =>
      let x := addConjunction A acc'.1 (a ||| b)
      (x.1, acc'.2 || x.2)) acc) ([], false)
    (r.1, r.2 || r.1.isEmpty)

def joinWith (A : Atoms) (D E : List Mask) : List Mask := (joinWithD A D E).1

/-- `CapabilityDisjunction::inclusiveJoinConjunction` (:793-823), the step that
handles each alternative of a `|`. If an existing conjunction already has all
of `c`'s atoms, `c` is dropped. Otherwise, if some existing conjunction `d`
shares target and stage keys with `c`, the UNION `d ∪ c` is queued in
`toAddAfter` and `c` itself is not added. Only when no conjunction shares keys
is `c` added as a separate alternative. -/
def inclusiveJoin (A : Atoms) (D after : List Mask) (c : Mask) : List Mask × List Mask :=
  if impossible A c then (D, after)
  else if D.any (fun d => subb c d) then (D, after)
  else match D.find? (fun d => shareKeys A d c) with
    | some d => (D, after ++ [d ||| c])
    | none => (D ++ [c], after)

/-- `removeImplied` (:767-791), loop for loop: for each `i`, every other `ii`
whose conjunction is contained in conjunction `i` is removed, by
`fastRemoveAt` when `ii > i` and by an order-keeping `removeAt` (with `i--`)
when `ii < i`. The state is `(i, ii, list)`; each step advances `ii`, advances
`i`, or removes an element, so `(n + 1) * (n + 1) + n` steps are enough. -/
def removeImplied (D : List Mask) : List Mask :=
  go ((D.length + 1) * (D.length + 1) + D.length) 0 0 D
where
  go : Nat → Nat → Nat → List Mask → List Mask
    | 0, _, _, l => l
    | fuel + 1, i, ii, l =>
      if hi : i < l.length then
        if hii : ii < l.length then
          if ii == i then go fuel i (ii + 1) l
          else if !(subb l[ii] l[i]) then go fuel i (ii + 1) l
          else if i < ii then go fuel i ii (fastRemoveAt l ii)
          else go fuel (i - 1) ii (l.eraseIdx ii)
        else go fuel (i + 1) 0 l
      else l

/-- `evaluateConjunction` (:903-916): join the canonical representations of the
atoms named in one `+`-chain. -/
def evalConjD (A : Atoms) (canon : Nat → List Mask) (names : List Nat) : List Mask × Bool :=
  names.foldl (fun acc n => let r := joinWithD A acc.1 (canon n); (r.1, acc.2 || r.2)) ([], false)

def evalConj (A : Atoms) (canon : Nat → List Mask) (names : List Nat) : List Mask :=
  (evalConjD A canon names).1

/-- The `exprVal` loop of `calcCanonicalRepresentation` (:930-944). -/
def exprValD (A : Atoms) (canon : Nat → List Mask) (expr : List (List Nat)) :
    List Mask × Bool :=
  expr.foldl (fun (Dacc : List Mask × Bool) conj =>
    let evalD := evalConjD A canon conj
    let (D', after) := evalD.1.foldl (fun (p : List Mask × List Mask) cc =>
      inclusiveJoin A p.1 p.2 cc) (Dacc.1, [])
    let D'' := D' ++ after
    (if after.isEmpty then D'' else removeImplied D'', Dacc.2 || evalD.2)) ([], false)

def exprVal (A : Atoms) (canon : Nat → List Mask) (expr : List (List Nat)) : List Mask :=
  (exprValD A canon expr).1

/-- `calcCanonicalRepresentation` (:918-948) before sorting: a `def` atom `self`
starts from `[{self}]`, an alias from `[]`; the result is that joined with
`exprVal`. The flag is true when the C++ generator reports an error for this
definition. -/
def canonicalD (A : Atoms) (canon : Nat → List Mask) (self : Option Nat)
    (expr : List (List Nat)) : List Mask × Bool :=
  let start : List Mask := match self with
    | some i => [Mask.atom i]
    | none => []
  let e := exprValD A canon expr
  let r := joinWithD A start e.1
  (r.1, e.2 || r.2)

def canonical (A : Atoms) (canon : Nat → List Mask) (self : Option Nat)
    (expr : List (List Nat)) : List Mask :=
  (canonicalD A canon self expr).1

/-- The atoms of a conjunction in increasing order, which is increasing
`enumValue` because atom `i` has `enumValue` `i + 1`. -/
def bits (m : Mask) : List Nat := (List.range m.log2.succ).filter (fun i => m.testBit i)

/-- The order `canonicalize` sorts conjunctions by (:874-885): compare the
sorted atom lists element by element; on a common prefix the shorter list is
first. -/
def lexLe : List Nat → List Nat → Bool
  | [], _ => true
  | _ :: _, [] => false
  | a :: as, b :: bs => if a < b then true else if b < a then false else lexLe as bs

/-- `CapabilityDisjunction::canonicalize` (:862-887): sort the conjunctions.
The atoms inside one conjunction are a `Mask`, which has no order. The C++
sort is `std::sort`, not stable, but a canonical representation has no two
equal conjunctions (`addConjunction` and `removeImplied` drop a conjunction
that another one contains), so any correct sort gives the same list. -/
def canonicalize (D : List Mask) : List Mask :=
  D.mergeSort (fun a b => lexLe (bits a) (bits b))

/-! ### The intended expansion

The capdef header (slang-capabilities.capdef:14-19) and the user guide
(05-capabilities.md:356-380) describe `+` as conjunction and `|` as
disjunction; a `def X : e` makes `X` imply `e` (capdef:22-23). -/

def intendedConj (A : Atoms) (canon : Nat → List Mask) (names : List Nat) : List Mask :=
  names.foldl (fun acc n => Intended.and A.groups acc (canon n)) [0]

def intendedExpr (A : Atoms) (canon : Nat → List Mask) (expr : List (List Nat)) : List Mask :=
  expr.foldl (fun D conj => Intended.or D (intendedConj A canon conj)) []

def intendedCanonical (A : Atoms) (canon : Nat → List Mask) (self : Option Nat)
    (expr : List (List Nat)) : List Mask :=
  match self, expr with
  | some i, [] => [Mask.atom i]
  | some i, _ => Intended.and A.groups [Mask.atom i] (intendedExpr A canon expr)
  | none, _ => intendedExpr A canon expr


/-! ### The capdef header's reading of `|`

slang-capabilities.capdef:23-38 describes `|` per "keyhole": rule 3 says only
`|` of *incompatible* sets makes a disjunction, and rule 7 says a set with an
empty keyhole is compatible with any key atom of that keyhole. Read literally,
`d | c` for compatible `d` and `c` is one set, their union, and this applies
to every compatible `d`. The user guide's own example
(05-capabilities.md:379-380: `[require(hlsl, sm_6_6)]` "will be evaluated to
`(hlsl+_sm_6_6)`") needs this reading: as a pure disjunction,
`sm_6_6 = _sm_6_6 | ... | sm_6_5` would be met by SM 6.5. -/

def headerOr1 (A : Atoms) (D : List Mask) (c : Mask) : List Mask :=
  if D.any (fun d => shareKeys A d c) then
    D.map (fun d => if shareKeys A d c then d ||| c else d)
  else D ++ [c]

def headerOr (A : Atoms) (D E : List Mask) : List Mask := E.foldl (headerOr1 A) D

def headerExpr (A : Atoms) (canon : Nat → List Mask) (expr : List (List Nat)) : List Mask :=
  expr.foldl (fun D conj => headerOr A D (intendedConj A canon conj)) []

def headerCanonical (A : Atoms) (canon : Nat → List Mask) (self : Option Nat)
    (expr : List (List Nat)) : List Mask :=
  match self, expr with
  | some i, [] => [Mask.atom i]
  | some i, _ => Intended.and A.groups [Mask.atom i] (headerExpr A canon expr)
  | none, _ => headerExpr A canon expr

end Slang.Capability.Generator

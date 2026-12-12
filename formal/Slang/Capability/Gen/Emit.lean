/-
The generated capability tables, computed with the transcribed generator
(`Slang.Capability.Generator.canonicalD` and `canonicalize`) and printed in
the layout of `generateDefinitions` and `generateDocumentation`
(tools/slang-capability-generator/capability-generator-main.cpp:959-1350).

Atom numbering: the `i`-th `def` in file order is atom `i` of the model
(`Mask.atom i`) and has `enumValue` `i + 1` in the C++ generator (:1136-1148),
because `CapabilityAtom::Invalid` is 0.
-/
import Slang.Capability.Generator
import Slang.Capability.Gen.Parse
import Std.Data.HashMap

namespace Slang.Capability.Gen

open Slang.Capability

/-- The definitions with their derived numbering. -/
structure Ctx where
  defs : Array Def
  /-- For each definition, its atom index if it is a `def`. -/
  atomOf : Array (Option Nat)
  /-- `enumValue` (:1136-1172): defs, then abstracts, then aliases. -/
  enumOf : Array Nat
  /-- Definition indices in `enumValue` order (`mapEnumValueToDef` without
  the leading `Invalid`). -/
  byEnum : Array Nat
  /-- The first definitions named `target` and `stage` (:597-601). -/
  ptrTarget : Option Nat
  ptrStage : Option Nat

def Ctx.make (defs : Array Def) : Ctx :=
  let idx := List.range defs.size
  let ofFlavor (f : Flavor) := idx.filter (fun i => defs[i]!.flavor == f)
  let byEnum := (ofFlavor .normal ++ ofFlavor .abstract ++ ofFlavor .alias).toArray
  let enumOf := byEnum.foldl (init := (Array.replicate defs.size 0, 1))
    (fun (p : Array Nat × Nat) d => (p.1.set! d p.2, p.2 + 1)) |>.1
  let atomOf := (ofFlavor .normal).foldl (init := (Array.replicate defs.size none, 0))
    (fun (p : Array (Option Nat) × Nat) d => (p.1.set! d (some p.2), p.2 + 1)) |>.1
  let firstNamed (n : String) := idx.find? (fun i => defs[i]!.name == n)
  { defs, atomOf, enumOf, byEnum, ptrTarget := firstNamed "target",
    ptrStage := firstNamed "stage" }

/-- `CapabilityDef::getAbstractBase` (:204-215). -/
def Ctx.abstractBase (c : Ctx) (i : Nat) : Option Nat :=
  let d := c.defs[i]!
  if d.flavor != .normal then none else
  match d.expr with
  | [a :: _] => if c.defs[a]!.flavor == .abstract then some a else none
  | _ => none

/-- The key atoms of each abstract base, as atom indices. -/
def Ctx.keysOf (c : Ctx) (b : Nat) : List Nat :=
  (List.range c.defs.size).filterMap fun i =>
    if c.abstractBase i == some b then c.atomOf[i]! else none

/-- What `Generator` needs: the key-atom groups for `isImpossible` and the
target and stage key atoms for `shareTargetAndStageAtom`. -/
def Ctx.atoms (c : Ctx) : Generator.Atoms :=
  let abstracts := (List.range c.defs.size).filter (fun i => c.defs[i]!.flavor == .abstract)
  { groups := abstracts.map c.keysOf
    targets := (c.ptrTarget.map c.keysOf).getD []
    stages := (c.ptrStage.map c.keysOf).getD [] }

/-- `calcCanonicalRepresentations` (:950-957): each definition in file order,
from the sorted canonical representations of the earlier ones. Returns the
canonical representation of every definition and whether any error
(20005/20006) was reported. -/
def Ctx.canonicals (c : Ctx) : Array (List Mask) × Bool :=
  let A := c.atoms
  c.defs.size.fold (init := ((#[] : Array (List Mask)), false))
    fun i _ (acc : Array (List Mask) × Bool) =>
      let canon : Nat → List Mask := fun j => acc.1[j]?.getD []
      let r := Generator.canonicalD A canon c.atomOf[i]! c.defs[i]!.expr
      (acc.1.push (Generator.canonicalize r.1), acc.2 || r.2)

/-! ### Printing -/

/-- A conjunction as the `UIntSet` the C++ generator builds
(`atomSetToUIntSet`, :990-997): bit `i + 1` for atom `i`. -/
def uintSetOfMask (m : Mask) : Nat := m <<< 1

/-- The 64-bit words of a `UIntSet` holding the set bits of `v`. The buffer
has `max / 64 + 1` words (`UIntSet::add` resizes to fit, core/slang-uint-set.h),
and none for the empty set. -/
def words (v : Nat) : List Nat :=
  if v = 0 then [] else
  (List.range (v.log2 / 64 + 1)).map fun w => (v >>> (64 * w)) % (2 ^ 64)

/-- `outputUIntSetGenerator` (:975-987). -/
def uintSetGenerator (name : String) (v : Nat) : String := Id.run do
  let ws := words v
  let data := name ++ "_data"
  let mut o := s!"inline static CapabilityAtomSet {name}()\n\{\n"
  o := o ++ s!"    CapabilityAtomSet {data};\n"
  o := o ++ s!"    {data}.resizeBackingBufferDirectly({ws.length});\n"
  for (w, k) in ws.zipIdx do
    o := o ++ s!"    {data}.addRawElement(UIntSet::Element({w}UL), {k}); \n"
  o := o ++ s!"    return {data};\n}\n"
  return o

/-- `slang-generated-capability-defs.h` (the `sbHeader` part of
`generateDefinitions`, :1120-1216). -/
def Ctx.header (c : Ctx) : String := Id.run do
  let mut o := "enum class CapabilityAtom\n{\n    Invalid,\n"
  for d in c.defs do
    if d.flavor == .normal then o := o ++ s!"    {d.name},\n"
  o := o ++ "    Count\n};\nenum class CapabilityName\n{\n    Invalid,\n"
  for i in c.byEnum do
    let d := c.defs[i]!
    if d.flavor == .normal then o := o ++ s!"    {d.name} = (int)CapabilityAtom::{d.name},\n"
    else o := o ++ s!"    {d.name},\n"
  o := o ++ "    Count\n};\n"
  let tCount := (List.range c.defs.size).countP (fun i => c.abstractBase i == c.ptrTarget)
  let sCount := (List.range c.defs.size).countP
    (fun i => c.abstractBase i != c.ptrTarget && c.abstractBase i == c.ptrStage)
  o := o ++ s!"\nenum \{\n    kCapabilityTargetCount = {tCount},\n"
  o := o ++ s!"    kCapabilityStageCount = {sCount},\n};\n\n"
  return o

/-- `slang-generated-capability-defs-impl.h` (the `sbCpp` part of
`generateDefinitions`, :1176-1350), given the sorted canonical
representations. -/
def Ctx.impl (c : Ctx) (canon : Array (List Mask)) : String := Id.run do
  let idx := List.range c.defs.size
  let anySet (p : Nat → Bool) : Nat :=
    idx.foldl (fun v i => if p i then v ||| (1 <<< c.enumOf[i]!) else v) 0
  let isT := fun i => c.abstractBase i == c.ptrTarget
  let isS := fun i => !isT i && c.abstractBase i == c.ptrStage
  let mut o := uintSetGenerator "generatorOf_kAnyTargetUIntSetBuffer" (anySet isT)
  o := o ++ "static CapabilityAtomSet kAnyTargetUIntSetBuffer = generatorOf_kAnyTargetUIntSetBuffer();\n"
  o := o ++ uintSetGenerator "generatorOf_kAnyStageUIntSetBuffer" (anySet isS)
  o := o ++ "static CapabilityAtomSet kAnyStageUIntSetBuffer = generatorOf_kAnyStageUIntSetBuffer();\n"
  -- `serializeConjunction` / `serializeDisjunction` (:1230-1274).
  let mut cache : Std.HashMap Nat Nat := {}
  let mut initNames : Array String := #[]
  let mut conjs : Array Nat := #[]
  let mut views : Array (Nat × Nat) := Array.replicate c.defs.size (0, 0)
  for i in idx do
    let first := conjs.size
    for (m, k) in (canon[i]!).zipIdx do
      let v := uintSetOfMask m
      match cache[v]? with
      | some j => conjs := conjs.push j
      | none =>
        let name := s!"generatorOf_{c.defs[i]!.name}_conjunction{k}"
        o := o ++ uintSetGenerator name v
        cache := cache.insert v initNames.size
        conjs := conjs.push initNames.size
        initNames := initNames.push (name ++ "()")
    views := views.set! i (first, conjs.size - first)
  o := o ++ "static CapabilityAtomSet kCapabilityArray[] = {\n"
  for n in initNames do o := o ++ s!"    {n},\n"
  o := o ++ "};\nstatic CapabilityAtomSet* kCapabilityConjunctions[] = {\n"
  for j in conjs do o := o ++ s!"    kCapabilityArray + {j}, \n"
  o := o ++ "};\n"
  o := o ++ "static const CapabilityAtomInfo kCapabilityNameInfos[int(CapabilityName::Count)] = {\n"
  o := o ++ "    { UnownedStringSlice::fromLiteral(\"Invalid\"), CapabilityNameFlavor::Concrete, CapabilityName::Invalid, 0, {nullptr, 0} },\n"
  for i in c.byEnum do
    let d := c.defs[i]!
    let fl := match d.flavor with
      | .normal => "Concrete" | .abstract => "Abstract" | .alias => "Alias"
    let base := match c.abstractBase i with
      | some b => c.defs[b]!.name
      | none => "Invalid"
    let (first, count) := views[i]!
    o := o ++ s!"    \{ UnownedStringSlice::fromLiteral(\"{d.name}\"), CapabilityNameFlavor::{fl}, CapabilityName::{base}, {d.rank}, \{ kCapabilityConjunctions + {first}, {count}} },\n"
  o := o ++ "};\n"
  o := o ++ "void freeCapabilityDefs()\n{\n"
  o := o ++ "    for (auto& cap : kCapabilityArray) { cap = CapabilityAtomSet(); }\n"
  o := o ++ "    kAnyTargetUIntSetBuffer = CapabilityAtomSet();\n"
  o := o ++ "    kAnyStageUIntSetBuffer = CapabilityAtomSet();\n}\n"
  return o

def groupNames : Array String :=
  #["Targets", "Stages", "Versions", "Extensions", "Compound Capabilities", "Other"]

def groupDescs : Array String := #[
  "Capabilities to specify code generation targets (`glsl`, `spirv`...)",
  "Capabilities to specify code generation stages (`vertex`, `fragment`...)",
  "Capabilities to specify versions of a code generation target (`sm_5_0`, `GLSL_400`...)",
  "Capabilities to specify extensions (`GL_EXT`, `SPV_EXT`...)",
  "Capabilities to specify capabilities created by other capabilities (`raytracing`, `meshshading`...)",
  "Capabilities which may be deprecated"]

/-- Byte order of `strcmp`, which `String::operator<` uses
(core/slang-string.h:703). -/
def strLt (a b : String) : Bool :=
  let rec go : List UInt8 → List UInt8 → Bool
    | [], [] => false
    | [], _ :: _ => true
    | _ :: _, [] => false
    | x :: xs, y :: ys => if x < y then true else if y < x then false else go xs ys
  go a.toUTF8.toList b.toUTF8.toList

/-- The user-guide page (`generateDocumentation`, :1044-1112). -/
def Ctx.doc (c : Ctx) : String := Id.run do
  let mut o := "\n---\nlayout: user-guide\n---\n\nCapability Atoms\n============================\n\n### Sections:\n\n"
  for (g, k) in groupNames.toList.zipIdx do
    o := o ++ s!"{k + 1}. [{g}](#{asciiLower (g.map fun ch => if ch == ' ' then '-' else ch)})\n"
  let documented := c.defs.toList.filter fun d =>
    !isInternal d.name && d.flavor != .abstract && d.group.isSome
  for k in [0:groupNames.size] do
    o := o ++ s!"\n{groupNames[k]!}\n----------------------\n*{groupDescs[k]!}*\n"
    let inGroup := (documented.filter (·.group == some k)).mergeSort
      (fun a b => !strLt b.name a.name)
    for d in inGroup do
      o := o ++ s!"\n`{d.name}`\n{d.doc}"
  return o

end Slang.Capability.Gen

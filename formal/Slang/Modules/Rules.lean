/-
Declaration-site rules where the documents and the compiler can be compared without lookup:
legacy-module detection, the interface-witness visibility rule, the "signature exposes a less
visible type" rule, and the private / higher-than-parent declaration checks.
-/
import Slang.Modules.Core

namespace Slang.Modules

/-! ## Legacy modules -/

/-- What the parser sees in a module's source that matters for legacy detection. -/
structure ModSyntax where
  moduleDeclAtStart : Bool
  /-- A `module` declaration after some other declaration. -/
  moduleDeclLater : Bool
  hasInclude : Bool
  hasVisKeyword : Bool
  /-- `#language slang <v>`: `none`, or 2018 for `legacy`, 2025, 2026. -/
  lang : Option Nat
  deriving DecidableEq, Repr

/-- Guide 04:246-249: legacy iff no `module` declaration at the beginning, no `__include`, no
visibility modifier. -/
def legacyG (s : ModSyntax) : Bool :=
  !s.moduleDeclAtStart && !s.hasInclude && !s.hasVisKeyword

/-- The compiler: the module's language version starts as the default (legacy) unless
`#language` sets one, and the parser upgrades it to 2025 on any `module` declaration, any
`__include`, any visibility modifier (`maybeUpgradeLanguageVersionFromLegacy`,
slang-parser.cpp:1340-1550); legacy means the version is still legacy at the end. -/
def legacyC (s : ModSyntax) : Bool :=
  !s.moduleDeclAtStart && !s.moduleDeclLater && !s.hasInclude && !s.hasVisKeyword &&
    (s.lang == none || s.lang == some 2018)

/-! ## Interface witnesses -/

/-- Guide 04:204: with struct visibility `vs`, requirement visibility `vr`, member visibility
`vm`, `vm` must not be lower than `min(vs, vr)`. -/
def witnessOkG (vs vr vm : Vis) : Bool := (Vis.min vs vr).rank ≤ vm.rank

/-- Spec types-interface.md:91-92: the member may not be more visible than the requirement; it
may be less visible. -/
def witnessOkS (_vs vr vm : Vis) : Bool := vm.rank ≤ vr.rank

/-- The compiler has no such check: `getDeclVisibility` of a witness is read only to give a
synthesized member `min(parent, requirement)` (slang-check-decl.cpp:8049-8056). -/
def witnessOkC (_vs _vr _vm : Vis) : Bool := true

/-! ## Signatures -/

/-- The visibilities a declaration's signature mentions. -/
structure Sig where
  declVis : Vis
  /-- Result type, parameter types, the declared type of a variable or alias. -/
  typeVis : List Vis
  /-- Interfaces named in generic constraints and in an inheritance clause. -/
  constraintVis : List Vis
  deriving DecidableEq, Repr

/-- Guide 04:202: a declaration must not expose a less visible entity through its signature. -/
def sigOkG (s : Sig) : Bool :=
  (s.typeVis ++ s.constraintVis).all (fun x => s.declVis.rank ≤ x.rank)

/-- The compiler (`checkVisibility`, slang-check-modifier.cpp:2391-2442) checks the result,
error and parameter types of a callable, the type of a variable or property and the aliased
type; generic constraints and inheritance clauses are not checked. -/
def sigOkC (s : Sig) : Bool :=
  s.typeVis.all (fun x => s.declVis.rank ≤ x.rank)

/-! ## Private and higher-than-parent -/

/-- The compiler's E30603: `private` on a declaration whose parent is not a struct or extension
(a top-level or namespace member, slang-check-modifier.cpp:2254-2283), or on an interface
requirement. -/
def privateErrC (v : View) (d : Decl) : Bool :=
  d.vis == some .priv &&
    match parentOf v d with
    | some q => !isTypeLike q.kind
    | none => true

/-- The guide adds 04:205: a type definition cannot be private. -/
def privateErrG (v : View) (d : Decl) : Bool :=
  privateErrC v d || (d.vis == some .priv && (d.kind == .agg || d.kind == .iface || d.kind == .ty))

/-- The compiler's E30601: compare with the nearest struct, extension or interface, searching
from the declaration itself (slang-check-modifier.cpp:2444-2456), so a nested type is compared
with itself and never fails. -/
def higherErrC (v : View) (d : Decl) : Bool :=
  match (d :: chainFrom v v.size d.parent).find? (fun c => isTypeLike c.kind || c.kind == .iface) with
  | some q => (effVis v v.size q).rank < (effVis v v.size d).rank
  | none => false

/-- Guide 04:203: a member of a struct, interface or other aggregate cannot be more visible
than its parent. -/
def higherErrG (v : View) (d : Decl) : Bool :=
  match parentOf v d with
  | some q =>
    (isTypeLike q.kind || q.kind == .iface) &&
      (effVis v v.size q).rank < (effVis v v.size d).rank
  | none => false

end Slang.Modules

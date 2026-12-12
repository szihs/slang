/-
Modules, visibility and name lookup.

A program is a list of modules (each with a primary file and any number of `__include`d files),
a flat list of declarations with parent pointers, a list of `import` edges and a list of
file-level `using` directives.  Two decidable functions are defined:

* `visible v u d` -- may the use site `u` refer to declaration `d` (the access check);
* `lookup v u` -- the declarations the name at `u` finds, after shadowing and before the access
  check, and `resolve` -- the outcome after the access check and overload choice.

Where the documents and the compiler differ, both rules are modelled and named:

* the user guide (`docs/user-guide/04-modules-and-access-control.md`, "guide"),
* the language spec (`external/spec/specification/declarations.md`, "spec"),
* the compiler at 986e2f3d82 (`getDeclVisibility`, `isDeclVisibleFromScope` in
  `slang-check-decl.cpp:24006` and `slang-check-expr.cpp:1259`, `_lookUpInScopes` in
  `slang-lookup.cpp:830`, `getScopeRank` in `slang-check-overload.cpp:2217`), suffix `C`.

Every semantic function reads the program only through a `View`, whose fields depend only on
the members of the declaration, import and using lists (never on their order), so order
independence is a theorem about `viewOf` alone (`Theorems.lean`).
-/
namespace Slang.Modules

inductive Vis where
  | priv
  | intern
  | pub
  deriving DecidableEq, Repr, Inhabited

def Vis.rank : Vis → Nat
  | .priv => 0
  | .intern => 1
  | .pub => 2

def Vis.min (a b : Vis) : Vis := if a.rank ≤ b.rank then a else b

inductive Kind where
  /-- A function with this many `int` parameters; also the container of its locals. -/
  | fn (arity : Nat)
  /-- A value: a `static const int`, an enum case, or a local variable. -/
  | val
  /-- A leaf type (a struct whose members are not modelled, a `typealias`). -/
  | ty
  /-- A namespace (top level only). -/
  | ns
  /-- A struct (container of members). -/
  | agg
  /-- An extension of the struct with this declaration id (container of members). -/
  | ext (target : Nat)
  /-- An interface (container of requirements). -/
  | iface
  deriving DecidableEq, Repr, Inhabited

def Kind.isFn : Kind → Bool
  | .fn _ => true
  | _ => false

def Kind.arity : Kind → Nat
  | .fn n => n
  | _ => 0

structure Decl where
  id : Nat
  name : String
  kind : Kind
  /-- The explicit access modifier, if any. -/
  vis : Option Vis
  parent : Option Nat
  mod : Nat
  file : Nat
  /-- A local variable declared after the use site in the same block. -/
  late : Bool := false
  deriving DecidableEq, Repr, Inhabited

structure ModInfo where
  id : Nat
  primary : Nat
  /-- The module is in the legacy language (all declarations public). -/
  legacy : Bool
  /-- `#language slang 2026` or later. -/
  v2026 : Bool
  deriving DecidableEq, Repr, Inhabited

structure Import where
  /-- The importing module and the file the `import` is written in. -/
  mod : Nat
  file : Nat
  target : Nat
  /-- `__exported import`. -/
  exported : Bool
  deriving DecidableEq, Repr, Inhabited

structure Using where
  file : Nat
  ns : String
  deriving DecidableEq, Repr, Inhabited

structure Program where
  mods : List ModInfo
  decls : List Decl
  imports : List Import
  usings : List Using
  deriving Repr, Inhabited

/-- What the semantics may know about a program: lookups by id, and quantifiers over the
declaration, import and using lists. -/
structure View where
  getDecl : Nat → Option Decl
  getMod : Nat → ModInfo
  decls : List Decl
  anyImport : (Import → Bool) → Bool
  anyUsing : (Using → Bool) → Bool
  size : Nat

def viewOf (p : Program) : View where
  getDecl i := p.decls.find? (fun d => d.id == i)
  getMod m := (p.mods.find? (fun x => x.id == m)).getD { id := m, primary := 0, legacy := false, v2026 := false }
  decls := p.decls
  anyImport f := p.imports.any f
  anyUsing f := p.usings.any f
  size := p.decls.length + 1

/-! ## Effective visibility (`getDeclVisibility`) -/

/-- The parent declaration, if the parent is a declaration (not the file or module). -/
def parentOf (v : View) (d : Decl) : Option Decl :=
  match d.parent with
  | some i => v.getDecl i
  | none => none

/-- Effective visibility.  An explicit modifier wins.  Otherwise, in a 2026 module, a member of
a struct takes the struct's effective visibility (guide 04:185-197); a member of an interface
takes the interface's (guide 04:185, spec types-interface.md:87-88); a legacy module makes
everything public (guide 04:244); a namespace is public; anything else is `internal`
(guide 04:185).  The compiler's `getDeclVisibility` has the same cases in the same order. -/
def effVis (v : View) : Nat → Decl → Vis
  | 0, _ => .intern
  | fuel + 1, d =>
    match d.vis with
    | some x => x
    | none =>
      let m := v.getMod d.mod
      match parentOf v d with
      | some q =>
        if m.v2026 && q.kind == .agg then effVis v fuel q
        else if q.kind == .iface then effVis v fuel q
        else if m.legacy then .pub
        else if d.kind == .ns then .pub
        else .intern
      | none =>
        if m.legacy then .pub
        else if d.kind == .ns then .pub
        else .intern

/-- The containers around a position, innermost first, starting at declaration id `i`. -/
def chainFrom (v : View) : Nat → Option Nat → List Decl
  | 0, _ => []
  | _, none => []
  | fuel + 1, some i =>
    match v.getDecl i with
    | none => []
    | some d => d :: chainFrom v fuel d.parent

def isTypeLike (k : Kind) : Bool :=
  match k with
  | .agg => true
  | .ext _ => true
  | _ => false

/-- The struct a container stands for: itself, or the target of an extension. -/
def targetOf (d : Decl) : Option Nat :=
  match d.kind with
  | .agg => some d.id
  | .ext t => some t
  | _ => none

def isOwnerKind (k : Kind) : Bool :=
  match k with
  | .agg => true
  | .ext _ => true
  | .ns => true
  | _ => false

/-- The container that owns a `private` declaration in the compiler: the nearest struct,
extension or namespace, searching from the declaration itself (`isDeclVisibleFromScope`,
slang-check-expr.cpp:1274-1281).  A private nested struct therefore owns itself. -/
def privOwnerC (v : View) (d : Decl) : Option Decl :=
  (d :: chainFrom v v.size d.parent).find? (fun c => isOwnerKind c.kind)

/-- The guide's owner: the type the declaration is a member of (guide 04:130, "visible to other
symbols in the same type"), searching from the parent. -/
def privOwnerG (v : View) (d : Decl) : Option Decl :=
  (chainFrom v v.size d.parent).find? (fun c => isOwnerKind c.kind)

/-- A use site.  `container` is the innermost declaration around it (a function body, a struct,
an extension, a namespace), `none` at file scope.  `call` is the argument count of a call. -/
inductive Form where
  | bare
  /-- `s.name` with `s` a value of the struct with this id. -/
  | member (agg : Nat)
  /-- `N.name` for a top-level namespace `N`. -/
  | qual (ns : String)
  deriving DecidableEq, Repr, Inhabited

structure Use where
  mod : Nat
  file : Nat
  container : Option Nat
  name : String
  call : Option Nat
  form : Form
  /-- The use is `x.id()`, a static method called through the name: the name's candidates are
  then ranked like functions (the member lookup on an overloaded type name builds an overload
  set of the `id` methods, whose scope distance is the type's plus one). -/
  tyCall : Bool := false
  deriving DecidableEq, Repr, Inhabited

def useChain (v : View) (u : Use) : List Decl := chainFrom v v.size u.container

/-- Is a `private` declaration with owner `o` accessible from the containers `uc`: the owner
encloses the use, or (for a struct or extension owner) some struct or extension around the use
stands for the same struct (slang-check-expr.cpp:1283-1385; guide 04:130 for extensions). -/
def privOK (uc : List Decl) (o : Decl) : Bool :=
  uc.any (fun c => c.id == o.id) ||
    match targetOf o with
    | some t => uc.any (fun c => targetOf c == some t)
    | none => false

/-- The access check for a declaration whose effective visibility is `x`. -/
def visibleAs (v : View) (owner : View → Decl → Option Decl) (x : Vis) (u : Use) (d : Decl) : Bool :=
  match x with
  | .pub => true
  | .intern => d.mod == u.mod
  | .priv =>
    match owner v d with
    | some o => privOK (useChain v u) o
    | none => false

/-- The compiler's access check. -/
def visible (v : View) (u : Use) (d : Decl) : Bool :=
  visibleAs v privOwnerC (effVis v v.size d) u d

/-- The guide's access check (private owner from the parent). -/
def visibleG (v : View) (u : Use) (d : Decl) : Bool :=
  visibleAs v privOwnerG (effVis v v.size d) u d

/-! ## Which modules a use site sees -/

/-- `exportsB v n a t`: importing module `a` also brings in module `t`: `a = t`, or `a` has an
`__exported import` of a module that brings in `t` (spec declarations.md:49-58). -/
def exportsB (v : View) : Nat → Nat → Nat → Bool
  | 0, a, t => a == t
  | fuel + 1, a, t =>
    a == t || v.anyImport (fun i => i.mod == a && i.exported && exportsB v fuel i.target t)

/-- The compiler's re-export relation: like `exportsB`, but only an `__exported import` written in
the module's primary file counts.  The re-export walk reads `moduleDecl->getMembersOfType<ImportDecl>()`
(slang-check-decl.cpp:9958 and 19328), and an import in an `__include`d file is a member of that
file's `FileDecl`, not of the `ModuleDecl`. -/
def exportsC (v : View) : Nat → Nat → Nat → Bool
  | 0, a, t => a == t
  | fuel + 1, a, t =>
    a == t || v.anyImport (fun i => i.mod == a && i.exported && i.file == (v.getMod a).primary &&
      exportsC v fuel i.target t)

/-- The compiler: an `import` in any file of a module applies to every file of the module. -/
def seesC (v : View) (u : Use) (t : Nat) : Bool :=
  u.mod == t || v.anyImport (fun i => i.mod == u.mod && exportsC v v.size i.target t)

/-- The spec (declarations.md:26): an `import` applies to its own source unit only. -/
def seesS (v : View) (u : Use) (t : Nat) : Bool :=
  u.mod == t || v.anyImport (fun i => i.mod == u.mod && i.file == u.file && exportsB v v.size i.target t)

/-! ## Lookup (`_lookUpInScopes`) -/

/-- Is `d` a member of struct `t` as seen from `u`: declared in `t` itself, or in an extension
of `t` whose module `u` sees (spec declarations.md:652-653). -/
def memberOf (v : View) (sees : Use → Nat → Bool) (u : Use) (t : Nat) (d : Decl) : Bool :=
  match parentOf v d with
  | some q => q.id == t || (q.kind == .ext t && sees u q.mod)
  | none => false

/-- Is `d` declared in a top-level namespace called `n` of a module `u` sees; namespace blocks
with the same name merge across files and modules (guide 03-convenience-features.md:104). -/
def nsMember (v : View) (sees : Use → Nat → Bool) (u : Use) (n : String) (d : Decl) : Bool :=
  match parentOf v d with
  | some q => q.kind == .ns && q.name == n && q.parent == none && sees u q.mod
  | none => false

/-- The declarations named `u.name` that one container scope contributes. -/
def levelHit (v : View) (sees : Use → Nat → Bool) (u : Use) (c : Decl) (d : Decl) : Bool :=
  d.name == u.name && !d.late &&
    match c.kind with
    | .agg => memberOf v sees u c.id d
    | .ext t => memberOf v sees u t d
    | .ns => nsMember v sees u c.name d
    | _ => d.parent == some c.id

/-- The global level: top-level declarations of every module the use site sees, plus the
members of namespaces named by a `using` in the module's primary file (that `using` wires the
module scope, so it reaches every file of the module).  These scopes are peers (`nextSibling`
in `_lookUpInScopes`): a hit in one does not hide a hit in another. -/
def globalHit (v : View) (sees : Use → Nat → Bool) (u : Use) (d : Decl) : Bool :=
  d.name == u.name &&
    ((d.parent == none && sees u d.mod) ||
      match parentOf v d with
      | some q =>
        q.kind == .ns && q.parent == none && sees u q.mod &&
          v.anyUsing (fun us => us.file == (v.getMod u.mod).primary && us.ns == q.name)
      | none => false)

/-- An `__include`d file is a transparent `FileDecl` container with its own scope
(slang-session.cpp:2360): a use in that file first looks at the file's own top-level
declarations, and at the members of namespaces named by a `using` in that file, because
`visitUsingDecl` adds them as siblings of the using's own scope, here the file's
(slang-check-decl.cpp:19581-19621).  The primary file has no such level; its declarations and
its `using`s are the module's. -/
def fileHit (v : View) (sees : Use → Nat → Bool) (u : Use) (d : Decl) : Bool :=
  (v.getMod u.mod).primary != u.file && d.name == u.name &&
    ((d.parent == none && d.mod == u.mod && d.file == u.file) ||
      match parentOf v d with
      | some q =>
        q.kind == .ns && q.parent == none && sees u q.mod &&
          v.anyUsing (fun us => us.file == u.file && us.ns == q.name)
      | none => false)

/-- The scope levels of a bare name, innermost first.  The global level skips what the file
level already found (`thisFileDecl`, slang-lookup.cpp:864-873). -/
def levels (v : View) (sees : Use → Nat → Bool) (u : Use) : List (Decl → Bool) :=
  (useChain v u).map (fun c => levelHit v sees u c) ++
    [fileHit v sees u, fun d => globalHit v sees u d && !fileHit v sees u d]

/-- Walk the levels, accumulating hits.  Lookup stops after a level once the accumulated result
is a single declaration that is not a function; with two or more hits, or a function, it goes
on outward (slang-lookup.cpp:1030-1043).  A declaration found again at an outer level (a
namespace member reached both from inside the namespace and through `using`) is counted once. -/
def walk (ds : List Decl) : List Decl → List (Decl → Bool) → List Decl
  | acc, [] => acc
  | acc, f :: rest =>
    let acc' := acc ++ ds.filter (fun d => f d && !acc.any (fun e => e.id == d.id))
    if acc'.length == 1 && acc'.all (fun d => !d.kind.isFn) then acc'
    else walk ds acc' rest

/-- The declarations a name finds, before the access check. -/
def lookupWith (v : View) (sees : Use → Nat → Bool) (u : Use) : List Decl :=
  match u.form with
  | .bare => walk v.decls [] (levels v sees u)
  | .member t => v.decls.filter (fun d => d.name == u.name && memberOf v sees u t d)
  | .qual n => v.decls.filter (fun d => d.name == u.name && nsMember v sees u n d)

def lookup (v : View) (u : Use) : List Decl := lookupWith v (seesC v) u

/-! ## Overload choice by scope distance (`getScopeRank`) -/

/-- A node of the declaration tree: a declaration, an `__include`d file (a transparent
`FileDecl` under the module, slang-session.cpp:2360), or the module. -/
inductive Node where
  | d (id : Nat)
  | file (f : Nat)
  | mod (m : Nat)
  deriving DecidableEq, Repr, Inhabited

/-- The file and module nodes above a top-level declaration of file `f` in module `m`; the
primary file has no node of its own. -/
def outerNodes (v : View) (m f : Nat) : List Node :=
  if (v.getMod m).primary == f then [.mod m] else [.file f, .mod m]

/-- The path from a use site to the root, innermost first. -/
def refPath (v : View) (u : Use) : List Node :=
  (useChain v u).map (fun c => Node.d c.id) ++ outerNodes v u.mod u.file

/-- The path from a candidate (itself first) to the root. -/
def candPath (v : View) (d : Decl) : List Node :=
  let ch := d :: chainFrom v v.size d.parent
  ch.map (fun c => Node.d c.id) ++ outerNodes v d.mod d.file

/-- Index of the first element of `l` satisfying `p`. -/
def idxOf {α : Type} (p : α → Bool) : List α → Option Nat
  | [] => none
  | a :: l => if p a then some 0 else (idxOf p l).map (· + 1)

/-- Distance between a candidate and the use site through their nearest common node:
`some (i + j)` with `j` steps from the candidate and `i` from the use site.  With `zeroQuirk`
a common node at the use site itself (`i = 0`) counts as no common node, as
`distanceToCommonPrefix` does (slang-check-overload.cpp:2263-2264). -/
def scopeDist (v : View) (zeroQuirk : Bool) (u : Use) (d : Decl) : Option Nat :=
  let rp := refPath v u
  let cp := candPath v d
  match idxOf (fun n => rp.contains n) cp with
  | none => none
  | some j =>
    match idxOf (fun n => n == cp.getD j (.mod 0)) rp with
    | none => none
    | some i => if zeroQuirk && i == 0 then none else some (i + j)

/-- `a` is at least as good as `b`: a present distance beats none; smaller is better. -/
def distLe : Option Nat → Option Nat → Bool
  | some a, some b => a ≤ b
  | some _, none => true
  | none, none => true
  | none, some _ => false

/-! ## Outcome -/

inductive Outcome where
  | ok (id : Nat)
  /-- E30015 undefined identifier / E30027 member not found. -/
  | notFound
  /-- E30600 declaration not accessible. -/
  | inaccessible
  /-- E39999 ambiguous reference or call. -/
  | ambiguous
  /-- E39999 no overload applicable (wrong argument count). -/
  | noApplicable
  /-- E30016 a call of something that is not a function. -/
  | notCallable
  deriving DecidableEq, Repr, Inhabited

def Outcome.tag : Outcome → String
  | .ok _ => "ok"
  | .notFound => "notfound"
  | .inaccessible => "inaccessible"
  | .ambiguous => "ambiguous"
  | .noApplicable => "noapplicable"
  | .notCallable => "notcallable"

/-- The single element of a one-element list, else `other`. -/
def choose (l : List Decl) (other : Outcome) : Outcome :=
  if l.length == 1 then .ok (l.headD default).id else other

/-- Among the applicable functions, those at the smallest scope distance. -/
def bestOf (dist : Decl → Option Nat) (app : List Decl) : List Decl :=
  app.filter (fun d => app.all (fun e => distLe (dist d) (dist e)))

/-- The outcome for the accessible candidates `ok` (non-empty). -/
def pick (dist : Use → Decl → Option Nat) (u : Use) (ok : List Decl) : Outcome :=
  if u.tyCall && ok.all (fun d => d.kind == .ty) then
    choose (bestOf (dist u) ok) .ambiguous
  else if ok.all (fun d => d.kind.isFn) then
    match u.call with
    | none => choose ok .ambiguous
    | some n =>
      let app := ok.filter (fun d => d.kind.arity == n)
      if app.isEmpty then .noApplicable
      else choose (bestOf (dist u) app) .ambiguous
  else
    match u.call with
    | some _ => if ok.length == 1 then .notCallable else .ambiguous
    | none => choose ok .ambiguous

/-- The access check, then the overload choice.  Inaccessible candidates are removed first
(`filterLookupResultByVisibilityAndDiagnose`); if none is left, E30600.  If every survivor is a
function, the applicable ones (argument count) are ranked by scope distance and a unique best
wins (`CompareOverloadCandidates`); any other set of two or more is ambiguous. -/
def resolveWith (vis : Use → Decl → Bool) (dist : Use → Decl → Option Nat)
    (u : Use) (found : List Decl) : Outcome :=
  if found.isEmpty then .notFound
  else
    let ok := found.filter (vis u)
    if ok.isEmpty then .inaccessible else pick dist u ok

/-- `d` is declared in the body of an `extension`. -/
def isExtMember (v : View) (d : Decl) : Bool :=
  match d.parent with
  | none => false
  | some p =>
    match v.getDecl p with
    | some e => match e.kind with
      | .ext _ => true
      | _ => false
    | none => false

/-- The compiler's ranking of two applicable candidates, smaller first.  `CompareLookupResultItems`
(slang-check-overload.cpp:2022-2043) prefers a declaration that is not in an extension before it
looks at scope distance (`getScopeRank`, reached only on a tie, slang-check-overload.cpp:2348 and
2405); a missing common node (-1) loses to any distance.  So a member that an extension adds to
`S` loses to a global function of the same signature even inside `S`'s own methods. -/
def rankC (v : View) (u : Use) (d : Decl) : Option Nat :=
  let k := 4 * v.size + 8
  some ((if isExtMember v d then 2 * k else 0) + (scopeDist v true u d).getD k)

/-- A member that an extension of `S` adds, placed as if it were declared in `S`'s body: the
reading under which the inner-scope rule treats it as a member of `S`. -/
def asMember (v : View) (d : Decl) : Decl :=
  match d.parent with
  | none => d
  | some p =>
    match v.getDecl p with
    | some e => match e.kind with
      | .ext t => match v.getDecl t with
        | some s => { d with parent := some t, mod := s.mod, file := s.file }
        | none => d
      | _ => d
    | none => d

/-- The intended ranking: the inner scope wins (slang-check-overload.cpp:2381-2388), with members
added by an extension counted as members of the extended type. -/
def distD (v : View) (u : Use) (d : Decl) : Option Nat :=
  scopeDist v false u (asMember v d)

/-- The compiler's outcome. -/
def resolveC (v : View) (u : Use) : Outcome :=
  resolveWith (visible v) (rankC v) u (lookup v u)

/-- The outcome under the documented rules: the guide's private owner, the spec's per-file
`import`, and the inner scope winning over the outer one (the compiler's own comment at
slang-check-overload.cpp:2381-2388). -/
def resolveD (v : View) (u : Use) : Outcome :=
  resolveWith (visibleG v) (distD v) u (lookupWith v (seesS v) u)

/-- The compiler's rule with the per-file `import` of the spec only. -/
def resolveCS (v : View) (u : Use) : Outcome :=
  resolveWith (visible v) (rankC v) u (lookupWith v (seesS v) u)

/-- The compiler's rule with the intended scope ranking only. -/
def resolveCI (v : View) (u : Use) : Outcome :=
  resolveWith (visible v) (distD v) u (lookup v u)

end Slang.Modules

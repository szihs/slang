/-
General properties of the access check and of lookup, and concrete programs that separate the
documents from each other and from the compiler.
-/
import Slang.Modules.Core
import Slang.Modules.Rules

namespace Slang.Modules

/-! ## The access check -/

/-- Anything accessible when declared `internal` is accessible when declared `public`. -/
theorem intern_implies_pub (v : View) (owner : View → Decl → Option Decl) (u : Use) (d : Decl)
    (_h : visibleAs v owner .intern u d = true) : visibleAs v owner .pub u d = true := rfl

/-- An `internal` declaration is accessible exactly from its own module. -/
theorem intern_iff_same_module (v : View) (owner : View → Decl → Option Decl) (u : Use) (d : Decl) :
    visibleAs v owner .intern u d = true ↔ d.mod = u.mod := by
  simp [visibleAs]

/-- A `private` declaration the compiler lets a use site see has an owner (the nearest struct,
extension or namespace, from the declaration itself), and some container around the use site
is that owner or stands for the same struct. -/
theorem private_needs_owner (v : View) (u : Use) (d : Decl)
    (hv : effVis v v.size d = .priv) (h : visible v u d = true) :
    ∃ o, privOwnerC v d = some o ∧
      ∃ c ∈ useChain v u, c.id = o.id ∨ (targetOf o ≠ none ∧ targetOf c = targetOf o) := by
  simp only [visible, visibleAs, hv] at h
  cases ho : privOwnerC v d with
  | none => rw [ho] at h; simp at h
  | some o =>
    rw [ho] at h
    refine ⟨o, rfl, ?_⟩
    simp only [privOK, Bool.or_eq_true, List.any_eq_true, beq_iff_eq] at h
    rcases h with ⟨c, hc, he⟩ | h
    · exact ⟨c, hc, Or.inl he⟩
    · cases ht : targetOf o with
      | none => rw [ht] at h; simp at h
      | some t =>
        rw [ht] at h
        simp only [List.any_eq_true, beq_iff_eq] at h
        obtain ⟨c, hc, he⟩ := h
        exact ⟨c, hc, Or.inr ⟨by simp, he⟩⟩

/-! A program where `private` reaches further than `internal`: module 0 declares
`public struct S { private int x; }`; module 1 imports it and declares `extension S` with a
method `get`.  The private member is accessible in `get`; an `internal` one would not be. -/

def pPriv : Program where
  mods := [⟨0, 0, false, false⟩, ⟨1, 1, false, false⟩]
  decls := [
    { id := 1, name := "S", kind := .agg, vis := some .pub, parent := none, mod := 0, file := 0 },
    { id := 2, name := "x", kind := .val, vis := some .priv, parent := some 1, mod := 0, file := 0 },
    { id := 3, name := "", kind := .ext 1, vis := some .pub, parent := none, mod := 1, file := 1 },
    { id := 4, name := "get", kind := .fn 0, vis := none, parent := some 3, mod := 1, file := 1 }]
  imports := [⟨1, 1, 0, false⟩]
  usings := []

def uPriv : Use := { mod := 1, file := 1, container := some 4, name := "x", call := none, form := .bare }

def dPrivX : Decl :=
  { id := 2, name := "x", kind := .val, vis := some .priv, parent := some 1, mod := 0, file := 0 }

/-- The order `private < internal < public` is not an order of reach: a `private` member is
accessible from an extension in another module where the same member declared `internal`
would not be (guide 04:130 allows extensions; 04:154 confines `internal` to the module). -/
theorem private_reaches_past_internal :
    visibleAs (viewOf pPriv) privOwnerC .priv uPriv dPrivX = true ∧
      visibleAs (viewOf pPriv) privOwnerC .intern uPriv dPrivX = false := by
  decide

/-- The same program resolves `x` in `get` to the private member under the compiler. -/
theorem private_reaches_past_internal_lookup : resolveC (viewOf pPriv) uPriv = .ok 2 := by
  decide

/-! A private nested struct: `public struct O { private struct N {}; int get() { N n; ... } }`.
The compiler takes `N` itself as the owner of `N`, so `N` is not accessible in `O`'s method;
the guide's reading (owner = the enclosing type) makes it accessible. -/

def pNested : Program where
  mods := [⟨0, 0, false, true⟩]
  decls := [
    { id := 1, name := "O", kind := .agg, vis := some .pub, parent := none, mod := 0, file := 0 },
    { id := 2, name := "N", kind := .agg, vis := some .priv, parent := some 1, mod := 0, file := 0 },
    { id := 3, name := "get", kind := .fn 0, vis := none, parent := some 1, mod := 0, file := 0 }]
  imports := []
  usings := []

def uNested : Use := { mod := 0, file := 0, container := some 3, name := "N", call := none, form := .bare }

theorem private_nested_type_owner_differs :
    resolveC (viewOf pNested) uNested = .inaccessible ∧
      resolveD (viewOf pNested) uNested = .ok 2 := by
  decide

/-! ## Imports -/

theorem any_mono {α : Type} (l : List α) {f g : α → Bool} (h : ∀ j, f j = true → g j = true) :
    l.any f = true → l.any g = true := by
  simp only [List.any_eq_true]
  rintro ⟨x, hx, hf⟩
  exact ⟨x, hx, h x hf⟩

/-- More fuel never loses a module that `exportsB` finds. -/
theorem exportsB_mono (p : Program) :
    ∀ (n m a c : Nat), n ≤ m → exportsB (viewOf p) n a c = true →
      exportsB (viewOf p) m a c = true := by
  intro n
  induction n with
  | zero =>
    intro m a c _ h
    simp only [exportsB, beq_iff_eq] at h
    subst h
    cases m <;> simp [exportsB]
  | succ n ih =>
    intro m a c hm h
    obtain ⟨m, rfl⟩ : ∃ m', m = m' + 1 := ⟨m - 1, by omega⟩
    simp only [exportsB, viewOf, Bool.or_eq_true] at h ⊢
    rcases h with h | h
    · exact Or.inl h
    · right
      revert h
      apply any_mono
      intro j hj
      simp only [Bool.and_eq_true] at hj ⊢
      exact ⟨hj.1, ih m _ c (by omega) hj.2⟩

/-- `__exported import` is transitive: if importing `a` brings in `b` and importing `b` brings
in `c`, then importing `a` brings in `c` (spec declarations.md:49-58). -/
theorem exportsB_trans (p : Program) :
    ∀ (n k a b c : Nat), exportsB (viewOf p) n a b = true → exportsB (viewOf p) k b c = true →
      exportsB (viewOf p) (n + k) a c = true := by
  intro n
  induction n with
  | zero =>
    intro k a b c h1 h2
    simp only [exportsB, beq_iff_eq] at h1
    subst h1
    simpa using h2
  | succ n ih =>
    intro k a b c h1 h2
    have h1' := h1
    simp only [exportsB, viewOf, Bool.or_eq_true, beq_iff_eq] at h1'
    rcases h1' with rfl | h1'
    · exact exportsB_mono p k (n + 1 + k) a c (by omega) h2
    · rw [show n + 1 + k = (n + k) + 1 by omega]
      simp only [exportsB, viewOf, Bool.or_eq_true]
      right
      revert h1'
      apply any_mono
      intro j hj
      simp only [Bool.and_eq_true] at hj ⊢
      exact ⟨hj.1, ih k _ b c hj.2 h2⟩

/-- A single `__exported import` edge brings its target in. -/
theorem exportsB_edge (p : Program) (i : Import) (hi : i ∈ p.imports) (he : i.exported = true) :
    exportsB (viewOf p) 1 i.mod i.target = true := by
  simp only [exportsB, viewOf, Bool.or_eq_true, List.any_eq_true, Bool.and_eq_true, beq_iff_eq]
  exact Or.inr ⟨i, hi, ⟨⟨rfl, he⟩, by cases i.target <;> rfl⟩⟩

/-- If no import of module `b` is exported, importing `b` brings in nothing but `b`, for every
amount of fuel. -/
theorem exportsB_plain (p : Program) (b : Nat)
    (hb : ∀ i ∈ p.imports, i.mod = b → i.exported = false) :
    ∀ n t, exportsB (viewOf p) n b t = true → t = b := by
  intro n t h
  cases n with
  | zero => simp only [exportsB, beq_iff_eq] at h; exact h.symm
  | succ n =>
    simp only [exportsB, viewOf, Bool.or_eq_true, beq_iff_eq, List.any_eq_true,
      Bool.and_eq_true] at h
    rcases h with h | ⟨i, hi, ⟨⟨hm, he⟩, _⟩⟩
    · exact h.symm
    · rw [hb i hi hm] at he; exact absurd he (by simp)

/-! A plain `import` is not transitive: module 0 imports module 1, which imports module 2 with
a plain `import`; module 2's `public` function `f` is not found from module 0. -/

def pChain (exported : Bool) : Program where
  mods := [⟨0, 0, false, false⟩, ⟨1, 1, false, false⟩, ⟨2, 2, false, false⟩]
  decls := [{ id := 1, name := "f", kind := .fn 0, vis := some .pub, parent := none, mod := 2, file := 2 }]
  imports := [⟨0, 0, 1, false⟩, ⟨1, 1, 2, exported⟩]
  usings := []

def uChain : Use := { mod := 0, file := 0, container := none, name := "f", call := some 0, form := .bare }

theorem plain_import_not_transitive :
    resolveC (viewOf (pChain false)) uChain = .notFound ∧
      resolveC (viewOf (pChain true)) uChain = .ok 1 := by
  decide

/-! The spec says an `import` applies to its own source unit only (declarations.md:26); the
compiler applies it to the whole module.  Module 0 has a primary file 0 with `import m1;` and
an included file 3 that calls `m1`'s public `f`. -/

def pPerFile : Program where
  mods := [⟨0, 0, false, false⟩, ⟨1, 1, false, false⟩]
  decls := [{ id := 1, name := "f", kind := .fn 0, vis := some .pub, parent := none, mod := 1, file := 1 }]
  imports := [⟨0, 0, 1, false⟩]
  usings := []

def uPerFile : Use := { mod := 0, file := 3, container := none, name := "f", call := some 0, form := .bare }

theorem import_scope_spec_vs_compiler :
    resolveC (viewOf pPerFile) uPerFile = .ok 1 ∧ resolveD (viewOf pPerFile) uPerFile = .notFound := by
  decide

/-! ## Shadowing -/

/-- A level that finds exactly one declaration that is not a function ends the walk with that
declaration, whatever comes after: an inner variable, member or namespace member hides every
outer declaration of the same name. -/
theorem walk_single_nonfn (ds : List Decl) (f : Decl → Bool) (rest : List (Decl → Bool)) (d : Decl)
    (hf : ds.filter f = [d]) (hn : d.kind.isFn = false) :
    walk ds [] (f :: rest) = [d] := by
  simp [walk, hf, hn]

/-- Levels that find nothing are skipped. -/
theorem walk_skip_empty (ds : List Decl) (pre rest : List (Decl → Bool))
    (hpre : ∀ g ∈ pre, ds.filter g = []) :
    walk ds [] (pre ++ rest) = walk ds [] rest := by
  induction pre with
  | nil => rfl
  | cons g pre ih =>
    have hg := hpre g (List.mem_cons_self ..)
    simp only [List.cons_append, walk, List.nil_append, List.any_nil, Bool.not_false, Bool.and_true,
      hg, List.length_nil]
    exact ih (fun g' hg' => hpre g' (List.mem_cons_of_mem _ hg'))

/-- Inner hides outer: if every level inside level `f` finds nothing and `f` finds exactly one
non-function declaration `d`, lookup returns `[d]`. -/
theorem inner_hides_outer (ds : List Decl) (pre rest : List (Decl → Bool)) (f : Decl → Bool) (d : Decl)
    (hpre : ∀ g ∈ pre, ds.filter g = []) (hf : ds.filter f = [d]) (hn : d.kind.isFn = false) :
    walk ds [] (pre ++ f :: rest) = [d] := by
  rw [walk_skip_empty ds pre (f :: rest) hpre]
  exact walk_single_nonfn ds f rest d hf hn

/-- The module's own top-level declarations and those of imported modules are one level: two
accessible non-function declarations found there make a plain reference (not a call, not a
static call through a type name) ambiguous, whichever module each comes from. -/
theorem peers_are_ambiguous (vis : Use → Decl → Bool) (dist : Use → Decl → Option Nat) (u : Use)
    (found : List Decl) (d₁ d₂ : Decl) (h₁ : d₁ ∈ found) (h₂ : d₂ ∈ found) (hne : d₁ ≠ d₂)
    (hv₁ : vis u d₁ = true) (hv₂ : vis u d₂ = true) (hn : d₁.kind.isFn = false)
    (hc : u.call = none) (ht : u.tyCall = false) :
    resolveWith vis dist u found = .ambiguous := by
  have m₁ : d₁ ∈ found.filter (vis u) := List.mem_filter.mpr ⟨h₁, hv₁⟩
  have m₂ : d₂ ∈ found.filter (vis u) := List.mem_filter.mpr ⟨h₂, hv₂⟩
  have hne0 : found ≠ [] := List.ne_nil_of_mem h₁
  have hok0 : found.filter (vis u) ≠ [] := List.ne_nil_of_mem m₁
  have hall : (found.filter (vis u)).all (fun d => d.kind.isFn) = false := by
    rw [List.all_eq_false]; exact ⟨d₁, m₁, by simp [hn]⟩
  have hlen : (found.filter (vis u)).length ≠ 1 := by
    intro h
    match hl : found.filter (vis u), h with
    | [x], _ =>
      rw [hl] at m₁ m₂
      simp at m₁ m₂
      exact hne (m₁.trans m₂.symm)
  simp [resolveWith, pick, choose, List.isEmpty_iff, hne0, hok0, hall, hc, hlen, ht]

/-! ## Scope distance at the use site's own container

`int f()` at top level; `struct S { static int f(); int x = f(); int m() { return f(); } }`.
In the method body the member wins.  In the field initializer the use site's container is `S`,
the common node of `S.f` and the use site is the use site's own container (`i = 0`), which
`getScopeRank` treats as "no common node"; the global `f` wins. -/

def pRank : Program where
  mods := [⟨0, 0, false, false⟩]
  decls := [
    { id := 1, name := "f", kind := .fn 0, vis := none, parent := none, mod := 0, file := 0 },
    { id := 2, name := "S", kind := .agg, vis := none, parent := none, mod := 0, file := 0 },
    { id := 3, name := "f", kind := .fn 0, vis := none, parent := some 2, mod := 0, file := 0 },
    { id := 4, name := "m", kind := .fn 0, vis := none, parent := some 2, mod := 0, file := 0 }]
  imports := []
  usings := []

def uRankInit : Use := { mod := 0, file := 0, container := some 2, name := "f", call := some 0, form := .bare }
def uRankBody : Use := { mod := 0, file := 0, container := some 4, name := "f", call := some 0, form := .bare }

theorem scope_rank_initializer :
    resolveC (viewOf pRank) uRankInit = .ok 1 ∧ resolveCI (viewOf pRank) uRankInit = .ok 3 ∧
      resolveC (viewOf pRank) uRankBody = .ok 3 := by
  decide

/-! ## Rules -/

theorem legacy_guide_vs_compiler :
    legacyG ⟨false, true, false, false, none⟩ = true ∧ legacyC ⟨false, true, false, false, none⟩ = false ∧
    legacyG ⟨false, false, false, false, some 2025⟩ = true ∧
      legacyC ⟨false, false, false, false, some 2025⟩ = false := by
  decide

/-- The compiler's legacy condition implies the guide's. -/
theorem legacyC_implies_legacyG (s : ModSyntax) (h : legacyC s = true) : legacyG s = true := by
  simp only [legacyC, legacyG, Bool.and_eq_true, Bool.not_eq_true'] at h ⊢
  exact ⟨⟨h.1.1.1.1, h.1.1.2⟩, h.1.2⟩

/-- The guide's witness rule and the spec's disagree in both directions, and the compiler accepts
a witness the guide rejects. -/
theorem witness_rules_disagree :
    (witnessOkG .pub .pub .intern = false ∧ witnessOkS .pub .pub .intern = true) ∧
    (witnessOkG .pub .intern .pub = true ∧ witnessOkS .pub .intern .pub = false) ∧
    witnessOkC .pub .pub .intern = true := by
  decide

/-- In general the guide's rule is the reverse of the spec's whenever the struct is at least as
visible as the requirement: the guide asks `vm ≥ vr`, the spec `vm ≤ vr`, so both hold only
when `vm = vr`. -/
theorem witness_rules_reverse (vs vr vm : Vis) (h : vr.rank ≤ vs.rank) :
    (witnessOkG vs vr vm = true ∧ witnessOkS vs vr vm = true) ↔ vm.rank = vr.rank := by
  cases vs <;> cases vr <;> cases vm <;> simp_all [witnessOkG, witnessOkS, Vis.min, Vis.rank]

/-- A `public` generic function constrained by an `internal` interface passes the compiler's
check and fails the guide's. -/
theorem signature_constraint :
    sigOkC ⟨.pub, [.pub], [.intern]⟩ = true ∧ sigOkG ⟨.pub, [.pub], [.intern]⟩ = false := by
  decide

/-- Whatever the guide accepts, the compiler accepts. -/
theorem sigOkG_implies_sigOkC (s : Sig) (h : sigOkG s = true) : sigOkC s = true := by
  simp only [sigOkG, sigOkC, List.all_eq_true, List.mem_append] at h ⊢
  intro x hx; exact h x (Or.inl hx)

/-! ## The scope of an included file -/

/-- Module 0 (primary file 0) imports module 1, which has a public constant `K`; file 2 of
module 0 (an `__include`d file) declares its own `K`. -/
def pIncl : Program where
  mods := [⟨0, 0, false, false⟩, ⟨1, 1, false, false⟩]
  decls := [{ id := 1, name := "K", kind := .val, vis := some .pub, parent := none, mod := 1, file := 1 },
            { id := 2, name := "K", kind := .val, vis := none, parent := none, mod := 0, file := 2 }]
  imports := [⟨0, 0, 1, false⟩]
  usings := []

/-- Under the compiler's rules a use of `K` in the included file finds that file's own `K`
first (its `FileDecl` is a scope of its own), while the same use in the primary file sees the
module's `K` and the imported `K` at one level and is ambiguous (probe l16). -/
theorem included_file_scope :
    resolveC (viewOf pIncl) { mod := 0, file := 2, container := none, name := "K", call := none, form := .bare } = .ok 2 ∧
    resolveC (viewOf pIncl) { mod := 0, file := 0, container := none, name := "K", call := none, form := .bare } = .ambiguous := by
  decide

/-! ## Re-export from an included file -/

/-- Module 1 (primary file 1, included file 2) has `__exported import` of module 2 in its included
file 2; module 0 imports module 1 and uses `x` from module 2. -/
def pExpIncl : Program where
  mods := [⟨0, 0, false, false⟩, ⟨1, 1, false, false⟩, ⟨2, 3, false, false⟩]
  decls := [{ id := 1, name := "x", kind := .fn 0, vis := some .pub, parent := none, mod := 2, file := 3 }]
  imports := [⟨0, 0, 1, false⟩, ⟨1, 2, 2, true⟩]
  usings := []

/-- The spec's re-export (declarations.md:49-58) does not depend on which file of the module holds
the `__exported import`, so `x` resolves; the compiler re-exports only imports in the primary file,
so `x` is not found (run s2p074, repro r00). -/
theorem exported_import_in_included_file :
    resolveC (viewOf pExpIncl) { mod := 0, file := 0, container := none, name := "x", call := some 0, form := .bare } = .notFound ∧
    resolveD (viewOf pExpIncl) { mod := 0, file := 0, container := none, name := "x", call := some 0, form := .bare } = .ok 1 := by
  decide

/-! ## Members added by an extension -/

/-- `struct S0 { static int site() { return x(); } }`, `extension S0 { static int x() }` and a
global `int x()`, all in one file. -/
def pExtMember : Program where
  mods := [⟨0, 0, false, false⟩]
  decls := [{ id := 1, name := "S0", kind := .agg, vis := none, parent := none, mod := 0, file := 0 },
            { id := 2, name := "_", kind := .ext 1, vis := none, parent := none, mod := 0, file := 0 },
            { id := 3, name := "site", kind := .fn 0, vis := none, parent := some 1, mod := 0, file := 0 },
            { id := 4, name := "x", kind := .fn 0, vis := none, parent := some 2, mod := 0, file := 0 },
            { id := 5, name := "x", kind := .fn 0, vis := none, parent := none, mod := 0, file := 0 }]
  imports := []
  usings := []

/-- Inside `S0.site`, the compiler calls the global `x` (5): `CompareLookupResultItems` prefers a
non-extension declaration before scope distance is looked at.  The inner-scope rule (the
compiler's own comment, slang-check-overload.cpp:2381-2388) picks the member `S0.x` (4), as it
does when `x` is declared in the struct body (run s3p035, repro r13). -/
theorem extension_member_loses_to_global :
    resolveC (viewOf pExtMember) { mod := 0, file := 0, container := some 3, name := "x", call := some 0, form := .bare } = .ok 5 ∧
    resolveD (viewOf pExtMember) { mod := 0, file := 0, container := some 3, name := "x", call := some 0, form := .bare } = .ok 4 := by
  decide

end Slang.Modules

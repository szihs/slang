/-
Order independence: reordering the declarations (which is what reordering files or
`__include`s does), the modules, the `import` list or the `using` list changes neither the
access check nor the set of declarations a name finds nor the outcome.
-/
import Slang.Modules.Core

namespace Slang.Modules

/-- Two views that agree on everything except the order of the declaration list. -/
structure View.Equiv (v w : View) : Prop where
  getDecl : v.getDecl = w.getDecl
  getMod : v.getMod = w.getMod
  decls : v.decls.Perm w.decls
  anyImport : v.anyImport = w.anyImport
  anyUsing : v.anyUsing = w.anyUsing
  size : v.size = w.size

theorem find?_perm_of_nodup {α : Type} (key : α → Nat) (k : Nat) {l₁ l₂ : List α}
    (hp : l₁.Perm l₂) (hn : (l₁.map key).Nodup) :
    l₁.find? (fun a => key a == k) = l₂.find? (fun a => key a == k) := by
  have hn₂ : (l₂.map key).Nodup := (hp.map key).nodup_iff.mp hn
  -- Any two members with the same key are equal.
  have uniq : ∀ {l : List α}, (l.map key).Nodup → ∀ a ∈ l, ∀ b ∈ l, key a = key b → a = b := by
    intro l hl
    induction l with
    | nil => intro a ha; simp at ha
    | cons x t ih =>
      intro a ha b hb hab
      simp only [List.map_cons, List.nodup_cons, List.mem_map] at hl
      rcases List.mem_cons.mp ha with rfl | ha'
      · rcases List.mem_cons.mp hb with rfl | hb'
        · rfl
        · exact absurd ⟨b, hb', hab.symm⟩ hl.1
      · rcases List.mem_cons.mp hb with rfl | hb'
        · exact absurd ⟨a, ha', hab⟩ hl.1
        · exact ih hl.2 a ha' b hb' hab
  cases h₁ : l₁.find? (fun a => key a == k) with
  | none =>
    cases h₂ : l₂.find? (fun a => key a == k) with
    | none => rfl
    | some b =>
      have hb := List.mem_of_find?_eq_some h₂
      have hbk := List.find?_some h₂
      rw [List.find?_eq_none] at h₁
      exact absurd hbk (h₁ b (hp.mem_iff.mpr hb))
  | some a =>
    have ha := List.mem_of_find?_eq_some h₁
    have hak := List.find?_some h₁
    cases h₂ : l₂.find? (fun a => key a == k) with
    | none =>
      rw [List.find?_eq_none] at h₂
      exact absurd hak (h₂ a (hp.mem_iff.mp ha))
    | some b =>
      have hb := List.mem_of_find?_eq_some h₂
      have hbk := List.find?_some h₂
      have : key a = key b := by
        simp only [beq_iff_eq] at hak hbk; rw [hak, hbk]
      rw [uniq hn₂ a (hp.mem_iff.mp ha) b hb this]

theorem any_perm {α : Type} {l₁ l₂ : List α} (hp : l₁.Perm l₂) (f : α → Bool) :
    l₁.any f = l₂.any f := by
  cases h : l₂.any f with
  | true =>
    obtain ⟨x, hx, hfx⟩ := List.any_eq_true.mp h
    exact List.any_eq_true.mpr ⟨x, hp.mem_iff.mpr hx, hfx⟩
  | false =>
    rw [List.any_eq_false] at h ⊢
    intro x hx
    exact h x (hp.mem_iff.mp hx)

theorem all_perm {α : Type} {l₁ l₂ : List α} (hp : l₁.Perm l₂) (f : α → Bool) :
    l₁.all f = l₂.all f := by
  cases h : l₂.all f with
  | true =>
    rw [List.all_eq_true] at h ⊢
    intro x hx
    exact h x (hp.mem_iff.mp hx)
  | false =>
    obtain ⟨x, hx, hfx⟩ := List.all_eq_false.mp h
    exact List.all_eq_false.mpr ⟨x, hp.mem_iff.mpr hx, hfx⟩

/-- Permuting the declarations (with distinct ids), the modules (with distinct ids), the
imports and the usings gives an equivalent view. -/
theorem viewOf_equiv (p q : Program)
    (hd : p.decls.Perm q.decls) (hdn : (p.decls.map Decl.id).Nodup)
    (hm : p.mods.Perm q.mods) (hmn : (p.mods.map ModInfo.id).Nodup)
    (hi : p.imports.Perm q.imports) (hu : p.usings.Perm q.usings) :
    View.Equiv (viewOf p) (viewOf q) where
  getDecl := by
    funext i
    exact find?_perm_of_nodup Decl.id i hd hdn
  getMod := by
    funext m
    simp only [viewOf]
    rw [find?_perm_of_nodup ModInfo.id m hm hmn]
  decls := hd
  anyImport := by
    funext f
    exact any_perm hi f
  anyUsing := by
    funext f
    exact any_perm hu f
  size := by
    simp only [viewOf, hd.length_eq]

/-- Everything but the declaration list itself is shared by equivalent views, so a function
that does not read `decls` gives equal results. -/
theorem View.Equiv.eq_noDecls {v w : View} (h : View.Equiv v w) :
    ({ v with decls := [] } : View) = { w with decls := [] } := by
  obtain ⟨h1, h2, _, h4, h5, h6⟩ := h
  cases v; cases w
  simp_all

/-! The functions below never read `decls`; each equals itself on the view with `decls := []`. -/

theorem effVis_noDecls (v : View) (n : Nat) (d : Decl) :
    effVis v n d = effVis { v with decls := [] } n d := by
  induction n generalizing d with
  | zero => rfl
  | succ n ih =>
    simp only [effVis, parentOf]
    split <;> try rfl
    split <;> simp_all

theorem chainFrom_noDecls (v : View) (n : Nat) (i : Option Nat) :
    chainFrom v n i = chainFrom { v with decls := [] } n i := by
  induction n generalizing i with
  | zero => rfl
  | succ n ih =>
    cases i with
    | none => rfl
    | some i =>
      simp only [chainFrom]
      split <;> simp_all

theorem visible_noDecls (v : View) (u : Use) (d : Decl) :
    visible v u d = visible { v with decls := [] } u d := by
  simp only [visible, visibleAs, privOwnerC, useChain]
  rw [effVis_noDecls v v.size d, chainFrom_noDecls v v.size d.parent,
    chainFrom_noDecls v v.size u.container]

theorem visibleG_noDecls (v : View) (u : Use) (d : Decl) :
    visibleG v u d = visibleG { v with decls := [] } u d := by
  simp only [visibleG, visibleAs, privOwnerG, useChain]
  rw [effVis_noDecls v v.size d, chainFrom_noDecls v v.size d.parent,
    chainFrom_noDecls v v.size u.container]

/-- The access check is the same in equivalent views: it depends neither on the order of the
declarations nor on the imports. -/
theorem visible_equiv {v w : View} (h : View.Equiv v w) (u : Use) (d : Decl) :
    visible v u d = visible w u d := by
  rw [visible_noDecls v, visible_noDecls w, h.eq_noDecls]

theorem visibleG_equiv {v w : View} (h : View.Equiv v w) (u : Use) (d : Decl) :
    visibleG v u d = visibleG w u d := by
  rw [visibleG_noDecls v, visibleG_noDecls w, h.eq_noDecls]

theorem exportsB_noDecls (v : View) (n a t : Nat) :
    exportsB v n a t = exportsB { v with decls := [] } n a t := by
  induction n generalizing a with
  | zero => rfl
  | succ n ih =>
    simp only [exportsB]
    congr 1
    congr 1
    funext i
    rw [ih]

theorem exportsC_noDecls (v : View) (n a t : Nat) :
    exportsC v n a t = exportsC { v with decls := [] } n a t := by
  induction n generalizing a with
  | zero => rfl
  | succ n ih =>
    simp only [exportsC]
    congr 1
    congr 1
    funext i
    rw [ih]

theorem seesC_noDecls (v : View) (u : Use) (t : Nat) :
    seesC v u t = seesC { v with decls := [] } u t := by
  simp only [seesC]
  congr 1
  congr 1
  funext i
  rw [exportsC_noDecls]

theorem seesS_noDecls (v : View) (u : Use) (t : Nat) :
    seesS v u t = seesS { v with decls := [] } u t := by
  simp only [seesS]
  congr 1
  congr 1
  funext i
  rw [exportsB_noDecls]

theorem scopeDist_noDecls (v : View) (z : Bool) (u : Use) (d : Decl) :
    scopeDist v z u d = scopeDist { v with decls := [] } z u d := by
  simp only [scopeDist, refPath, candPath, useChain, outerNodes]
  rw [chainFrom_noDecls v v.size u.container, chainFrom_noDecls v v.size d.parent]

theorem scopeDist_equiv {v w : View} (h : View.Equiv v w) (z : Bool) (u : Use) (d : Decl) :
    scopeDist v z u d = scopeDist w z u d := by
  rw [scopeDist_noDecls v, scopeDist_noDecls w, h.eq_noDecls]

/-- A per-declaration test built from the view without its declaration list. -/
theorem levels_noDecls (v : View) (sees : Use → Nat → Bool) (u : Use) :
    levels v sees u = levels { v with decls := [] } sees u := by
  have h1 : levelHit v sees u = levelHit { v with decls := [] } sees u := rfl
  have h2 : globalHit v sees u = globalHit { v with decls := [] } sees u := rfl
  have h3 : fileHit v sees u = fileHit { v with decls := [] } sees u := rfl
  simp only [levels, useChain]
  rw [chainFrom_noDecls v v.size u.container, h1, h2, h3]

theorem walk_perm {ds₁ ds₂ : List Decl} (hd : ds₁.Perm ds₂) :
    ∀ (fs : List (Decl → Bool)) {a₁ a₂ : List Decl}, a₁.Perm a₂ →
      (walk ds₁ a₁ fs).Perm (walk ds₂ a₂ fs) := by
  intro fs
  induction fs with
  | nil => intro a₁ a₂ ha; exact ha
  | cons f rest ih =>
    intro a₁ a₂ ha
    have hany : (fun d : Decl => f d && !a₁.any (fun e => e.id == d.id)) =
        (fun d : Decl => f d && !a₂.any (fun e => e.id == d.id)) := by
      funext d; rw [any_perm ha]
    have hacc : (a₁ ++ ds₁.filter (fun d => f d && !a₁.any (fun e => e.id == d.id))).Perm
        (a₂ ++ ds₂.filter (fun d => f d && !a₂.any (fun e => e.id == d.id))) := by
      rw [hany]; exact ha.append (hd.filter _)
    simp only [walk]
    rw [hacc.length_eq, all_perm hacc]
    split
    · exact hacc
    · exact ih hacc

theorem lookupWith_perm {v w : View} (h : View.Equiv v w) (sees : Use → Nat → Bool) (u : Use) :
    (lookupWith v sees u).Perm (lookupWith w sees u) := by
  have hv := levels_noDecls v sees u
  have hw := levels_noDecls w sees u
  have hl : levels v sees u = levels w sees u := by rw [hv, hw, h.eq_noDecls]
  rcases hf : u.form with _ | t | n
  · simp only [lookupWith, hf]; rw [hl]; exact walk_perm h.decls _ (List.Perm.refl _)
  · simp only [lookupWith, hf]
    have : (fun d => d.name == u.name && memberOf v sees u t d) =
        (fun d => d.name == u.name && memberOf w sees u t d) := by
      funext d
      simp only [memberOf, parentOf, h.getDecl]
    rw [this]; exact h.decls.filter _
  · simp only [lookupWith, hf]
    have : (fun d => d.name == u.name && nsMember v sees u n d) =
        (fun d => d.name == u.name && nsMember w sees u n d) := by
      funext d
      simp only [nsMember, parentOf, h.getDecl]
    rw [this]; exact h.decls.filter _

theorem perm_length_one {α : Type} {l₁ l₂ : List α} (hp : l₁.Perm l₂) (h1 : l₁.length = 1) :
    l₁ = l₂ := by
  match l₁, h1 with
  | [a], _ => exact (List.perm_singleton.mp hp.symm).symm

theorem choose_perm {l₁ l₂ : List Decl} (hp : l₁.Perm l₂) (o : Outcome) :
    choose l₁ o = choose l₂ o := by
  unfold choose
  rw [hp.length_eq]
  split
  · next h => rw [perm_length_one hp (by rw [hp.length_eq]; simpa using h)]
  · rfl

theorem bestOf_perm (dist : Decl → Option Nat) {l₁ l₂ : List Decl} (hp : l₁.Perm l₂) :
    (bestOf dist l₁).Perm (bestOf dist l₂) := by
  unfold bestOf
  have : (fun d => l₁.all (fun e => distLe (dist d) (dist e))) =
      (fun d => l₂.all (fun e => distLe (dist d) (dist e))) := by
    funext d; exact all_perm hp _
  rw [this]
  exact hp.filter _

theorem pick_perm (dist : Use → Decl → Option Nat) (u : Use) {l₁ l₂ : List Decl}
    (hp : l₁.Perm l₂) : pick dist u l₁ = pick dist u l₂ := by
  unfold pick
  rw [all_perm hp, all_perm hp]
  split
  · exact choose_perm (bestOf_perm _ hp) _
  split
  · cases u.call with
    | none => exact choose_perm hp _
    | some n =>
      have happ := hp.filter (fun d => d.kind.arity == n)
      simp only [List.isEmpty_iff_length_eq_zero, happ.length_eq]
      split
      · rfl
      · exact choose_perm (bestOf_perm _ happ) _
  · cases u.call with
    | some _ => rw [hp.length_eq]
    | none => exact choose_perm hp _

/-- The outcome depends on the candidate list only up to order. -/
theorem resolveWith_perm (vis : Use → Decl → Bool) (dist : Use → Decl → Option Nat) (u : Use)
    {l₁ l₂ : List Decl} (hp : l₁.Perm l₂) :
    resolveWith vis dist u l₁ = resolveWith vis dist u l₂ := by
  have hok : (l₁.filter (vis u)).Perm (l₂.filter (vis u)) := hp.filter _
  unfold resolveWith
  simp only [List.isEmpty_iff_length_eq_zero, hp.length_eq, hok.length_eq]
  split
  · rfl
  split
  · rfl
  · exact pick_perm dist u hok

/-- Reordering files, `__include`s, modules, imports or usings (any permutation of the program's
lists, with distinct ids) does not change the compiler's outcome at any use site. -/
theorem resolveC_order_independent (p q : Program) (u : Use)
    (hd : p.decls.Perm q.decls) (hdn : (p.decls.map Decl.id).Nodup)
    (hm : p.mods.Perm q.mods) (hmn : (p.mods.map ModInfo.id).Nodup)
    (hi : p.imports.Perm q.imports) (hu : p.usings.Perm q.usings) :
    resolveC (viewOf p) u = resolveC (viewOf q) u := by
  have h := viewOf_equiv p q hd hdn hm hmn hi hu
  simp only [resolveC, lookup]
  have hs : seesC (viewOf p) = seesC (viewOf q) := by
    funext u t; rw [seesC_noDecls, seesC_noDecls (viewOf q), h.eq_noDecls]
  have hvis : visible (viewOf p) = visible (viewOf q) := by
    funext u d; exact visible_equiv h u d
  have hdist : rankC (viewOf p) = rankC (viewOf q) := by
    funext u d
    have he : isExtMember (viewOf p) d = isExtMember (viewOf q) d := by
      unfold isExtMember; rw [h.getDecl]
    simp only [rankC]
    rw [he, scopeDist_equiv h true u d, h.size]
  rw [hs, hvis, hdist]
  exact resolveWith_perm _ _ u (lookupWith_perm h _ u)

/-- The same for the documented rules. -/
theorem resolveD_order_independent (p q : Program) (u : Use)
    (hd : p.decls.Perm q.decls) (hdn : (p.decls.map Decl.id).Nodup)
    (hm : p.mods.Perm q.mods) (hmn : (p.mods.map ModInfo.id).Nodup)
    (hi : p.imports.Perm q.imports) (hu : p.usings.Perm q.usings) :
    resolveD (viewOf p) u = resolveD (viewOf q) u := by
  have h := viewOf_equiv p q hd hdn hm hmn hi hu
  simp only [resolveD]
  have hs : seesS (viewOf p) = seesS (viewOf q) := by
    funext u t; rw [seesS_noDecls, seesS_noDecls (viewOf q), h.eq_noDecls]
  have hvis : visibleG (viewOf p) = visibleG (viewOf q) := by
    funext u d; exact visibleG_equiv h u d
  have hdist : distD (viewOf p) = distD (viewOf q) := by
    funext u d
    have he : asMember (viewOf p) d = asMember (viewOf q) d := by
      unfold asMember; rw [h.getDecl]
    simp only [distD]
    rw [he, scopeDist_equiv h false u _]
  rw [hs, hvis, hdist]
  exact resolveWith_perm _ _ u (lookupWith_perm h _ u)

/-- The access check does not read the import list at all. -/
theorem visible_ignores_imports (v : View) (f : (Import → Bool) → Bool) (u : Use) (d : Decl) :
    visible v u d = visible { v with anyImport := f } u d := by
  rw [visible_noDecls v, visible_noDecls { v with anyImport := f }]
  simp only [visible, visibleAs, privOwnerC, useChain]
  rw [effVis_imports, chainFrom_imports, chainFrom_imports]
where
  effVis_imports : ∀ (n : Nat) (d : Decl), effVis { v with decls := [] } n d =
      effVis { v with decls := [], anyImport := f } n d := by
    intro n
    induction n with
    | zero => intro _; rfl
    | succ n ih =>
      intro d
      simp only [effVis, parentOf]
      split <;> try rfl
      split <;> simp_all
  chainFrom_imports : ∀ (n : Nat) (i : Option Nat), chainFrom { v with decls := [] } n i =
      chainFrom { v with decls := [], anyImport := f } n i := by
    intro n
    induction n with
    | zero => intro _; rfl
    | succ n ih =>
      intro i
      cases i with
      | none => rfl
      | some i =>
        simp only [chainFrom]
        split <;> simp_all

end Slang.Modules

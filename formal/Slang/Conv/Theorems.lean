/-
Properties of the conversion, overload and operator models.

Each property ends as a theorem or as a concrete counterexample (also a theorem). Finite facts
over the 12 scalar types are discharged with `decide` (kernel evaluation); no `native_decide`.
-/
import Slang.Conv.Impl
import Slang.Conv.Spec

namespace Slang.Conv.Theorems
open Slang.Conv Scalar Impl

/-! ## 1. Identity costs nothing, and only identity costs nothing -/

theorem cost_self (s : Scalar) : cost s s = 0 := by
  cases s <;> decide

theorem cost_pos_of_ne : ∀ a b : Scalar, a ≠ b → cost a b > 0 := by decide

/-- Every scalar-to-scalar conversion is implicit in the implementation (cost < Explicit). -/
theorem cost_lt_explicit : ∀ a b : Scalar, cost a b < cExplicit := by decide

/-- ...and the most expensive is the general conversion. -/
theorem cost_le_general : ∀ a b : Scalar, cost a b ≤ cGeneralConversion := by decide

/-! ## 2. "Better conversion" and candidate comparison

For a fixed source `s`, target `a` is a better conversion than `b` when `cost a s < cost b s`;
that is `<` on `Nat` pulled back along a function, hence irreflexive and transitive (so
acyclic). The interesting question is the comparison of *candidates*: the implementation sums
the argument costs (slang-check-overload.cpp:2305) and then breaks ties lexicographically. -/

def betterConv (s a b : Scalar) : Prop := cost a s < cost b s

theorem betterConv_irrefl (s a : Scalar) : ¬ betterConv s a a := Nat.lt_irrefl _

theorem betterConv_trans {s a b c : Scalar} :
    betterConv s a b → betterConv s b c → betterConv s a c := Nat.lt_trans

/-- Exact match beats every other single-parameter candidate. -/
theorem exact_wins : ∀ s t : Scalar, s ≠ t → pickVar s s t = .first := by decide

/-- Candidate choice between two declarations does not depend on their order. -/
theorem pickVar_swap : ∀ s t1 t2 : Scalar,
    pickVar s t2 t1 = match pickVar s t1 t2 with
      | .first => .second | .second => .first | .ambiguous => .ambiguous := by decide

/-- `f(float)` and `f(double)` called with an `int` are ambiguous (both cost 400). -/
theorem int_float_double_ambiguous : pickVar .i32 .f32 .f64 = .ambiguous := by decide

/-- `f(int8_t)` and `f(int16_t)` called with the literal `1` are ambiguous (both cost 23). -/
theorem lit_i8_i16_ambiguous : pickLit (.int 1 .i32) .i8 .i16 = .ambiguous := by decide

/-- Summed costs are not Pareto: `g(int64_t, int64_t)` beats `g(int, double)` for `(int, int)`
arguments (150+150 < 0+400) although the second is an exact match on the first argument. -/
theorem sum_not_pareto :
    cost .i64 .i32 + cost .i64 .i32 < cost .i32 .i32 + cost .f64 .i32 ∧
    cost .i32 .i32 < cost .i64 .i32 := by decide

/-! ### The frontier algorithm `AddOverloadCandidateInner` (slang-check-overload.cpp:2488-2569)

The candidate list is folded into a frontier: a new candidate removes every frontier member it
beats, and is kept unless some frontier member beats it. We prove that for any strict partial
order (irreflexive, transitive) the final frontier holds exactly the minimal candidates, so it is
independent of the order in which candidates were declared. -/

section Frontier
variable {α : Type} (lt : α → α → Prop) [DecidableRel lt]

def addCand (F : List α) (c : α) : List α :=
  let F' := F.filter (fun b => !decide (lt c b))
  if F.any (fun b => decide (lt b c)) then F' else F' ++ [c]

def frontier (l : List α) : List α := l.foldl (addCand lt) []

/-- Invariant: `F` holds exactly the minimal elements of `p`, and every element of `p` is in
`F` or beaten by some member of `F`. -/
def Inv (p F : List α) : Prop :=
  (∀ x, x ∈ F ↔ (x ∈ p ∧ ∀ y ∈ p, ¬ lt y x)) ∧
  (∀ y ∈ p, ∃ z ∈ F, z = y ∨ lt z y)

theorem inv_step (irrefl : ∀ a, ¬ lt a a) (trans : ∀ a b c, lt a b → lt b c → lt a c)
    (p F : List α) (c : α) (h : Inv lt p F) : Inv lt (p ++ [c]) (addCand lt F c) := by
  obtain ⟨hmem, hdom⟩ := h
  -- c is kept iff nothing in p beats it
  have keep_iff : (F.any (fun b => decide (lt b c)) = true) ↔ ∃ y ∈ p, lt y c := by
    simp only [List.any_eq_true, decide_eq_true_eq]
    constructor
    · rintro ⟨b, hb, hbc⟩; exact ⟨b, ((hmem b).1 hb).1, hbc⟩
    · rintro ⟨y, hy, hyc⟩
      obtain ⟨z, hz, hzy⟩ := hdom y hy
      rcases hzy with rfl | hzy
      · exact ⟨z, hz, hyc⟩
      · exact ⟨z, hz, trans _ _ _ hzy hyc⟩
  unfold addCand
  by_cases hk : F.any (fun b => decide (lt b c)) = true
  · -- c dropped
    obtain ⟨y, hy, hyc⟩ := keep_iff.1 hk
    simp only [hk, ite_true]
    refine ⟨?_, ?_⟩
    · intro x
      simp only [List.mem_filter, List.mem_append, List.mem_singleton, Bool.not_eq_true',
        decide_eq_false_iff_not]
      constructor
      · rintro ⟨hxF, hcx⟩
        obtain ⟨hxp, hmin⟩ := (hmem x).1 hxF
        refine ⟨Or.inl hxp, ?_⟩
        rintro z (hz | rfl)
        · exact hmin z hz
        · exact hcx
      · rintro ⟨hx, hmin⟩
        rcases hx with hxp | rfl
        · exact ⟨(hmem x).2 ⟨hxp, fun z hz => hmin z (Or.inl hz)⟩, hmin c (Or.inr rfl)⟩
        · exact absurd hyc (hmin y (Or.inl hy))
    · intro y' hy'
      simp only [List.mem_filter, Bool.not_eq_true', decide_eq_false_iff_not]
      -- a member b of F that beats c survives (c cannot beat b)
      obtain ⟨b, hbF, hbc⟩ : ∃ b ∈ F, lt b c := by
        simpa [List.any_eq_true] using hk
      have hb_surv : ¬ lt c b := fun hcb => irrefl _ (trans _ _ _ hbc hcb)
      rcases List.mem_append.1 hy' with hy'p | hy'c
      · obtain ⟨z, hzF, hzy⟩ := hdom y' hy'p
        by_cases hcz : lt c z
        · refine ⟨b, ⟨hbF, hb_surv⟩, Or.inr ?_⟩
          rcases hzy with rfl | hzy
          · exact trans _ _ _ hbc hcz
          · exact trans _ _ _ hbc (trans _ _ _ hcz hzy)
        · exact ⟨z, ⟨hzF, hcz⟩, hzy⟩
      · simp only [List.mem_singleton] at hy'c
        subst hy'c
        exact ⟨b, ⟨hbF, hb_surv⟩, Or.inr hbc⟩
  · -- c kept
    have hnone : ∀ y ∈ p, ¬ lt y c := fun y hy hyc => hk (keep_iff.2 ⟨y, hy, hyc⟩)
    simp only [hk, ite_false, Bool.false_eq_true]
    refine ⟨?_, ?_⟩
    · intro x
      simp only [List.mem_append, List.mem_filter, List.mem_singleton, Bool.not_eq_true',
        decide_eq_false_iff_not]
      constructor
      · rintro (⟨hxF, hcx⟩ | rfl)
        · obtain ⟨hxp, hmin⟩ := (hmem x).1 hxF
          refine ⟨Or.inl hxp, ?_⟩
          rintro z (hz | rfl)
          · exact hmin z hz
          · exact hcx
        · refine ⟨Or.inr rfl, ?_⟩
          rintro z (hz | rfl)
          · exact hnone z hz
          · exact irrefl _
      · rintro ⟨hx, hmin⟩
        rcases hx with hxp | rfl
        · exact Or.inl ⟨(hmem x).2 ⟨hxp, fun z hz => hmin z (Or.inl hz)⟩, hmin c (Or.inr rfl)⟩
        · exact Or.inr rfl
    · intro y' hy'
      simp only [List.mem_append, List.mem_filter, List.mem_singleton, Bool.not_eq_true',
        decide_eq_false_iff_not]
      rcases List.mem_append.1 hy' with hy'p | hy'c
      · obtain ⟨z, hzF, hzy⟩ := hdom y' hy'p
        by_cases hcz : lt c z
        · refine ⟨c, Or.inr rfl, Or.inr ?_⟩
          rcases hzy with rfl | hzy
          · exact hcz
          · exact trans _ _ _ hcz hzy
        · exact ⟨z, Or.inl ⟨hzF, hcz⟩, hzy⟩
      · simp only [List.mem_singleton] at hy'c
        exact ⟨c, Or.inr rfl, Or.inl hy'c.symm⟩

theorem inv_foldl (irrefl : ∀ a, ¬ lt a a) (trans : ∀ a b c, lt a b → lt b c → lt a c)
    (l p F : List α) (h : Inv lt p F) : Inv lt (p ++ l) (l.foldl (addCand lt) F) := by
  induction l generalizing p F with
  | nil => simpa using h
  | cons c l ih =>
    have := ih (p ++ [c]) (addCand lt F c) (inv_step lt irrefl trans p F c h)
    simpa [List.append_assoc] using this

/-- The selected candidates are exactly the minimal ones. -/
theorem mem_frontier (irrefl : ∀ a, ¬ lt a a) (trans : ∀ a b c, lt a b → lt b c → lt a c)
    (l : List α) (x : α) : x ∈ frontier lt l ↔ (x ∈ l ∧ ∀ y ∈ l, ¬ lt y x) := by
  have h0 : Inv lt [] ([] : List α) := ⟨by simp, by simp⟩
  have := inv_foldl lt irrefl trans l [] [] h0
  simpa [frontier] using this.1 x

/-- Declaration order does not matter for a strict partial order. -/
theorem frontier_perm (irrefl : ∀ a, ¬ lt a a) (trans : ∀ a b c, lt a b → lt b c → lt a c)
    (l l' : List α) (hp : l.Perm l') (x : α) : x ∈ frontier lt l ↔ x ∈ frontier lt l' := by
  rw [mem_frontier lt irrefl trans, mem_frontier lt irrefl trans]
  constructor
  · rintro ⟨hx, hmin⟩; exact ⟨hp.mem_iff.1 hx, fun y hy => hmin y (hp.mem_iff.2 hy)⟩
  · rintro ⟨hx, hmin⟩; exact ⟨hp.mem_iff.2 hx, fun y hy => hmin y (hp.mem_iff.1 hy)⟩

end Frontier

/-- The implementation's ranking keys for the cases the harness exercises: summed cost first,
then (only when neither candidate is generic) a further key such as scope distance or
`[OverloadRank]` (slang-check-overload.cpp:2305-2413, with the early `return 0` for generic
flavors at :2397-2403). -/
structure Key where
  cost : Nat
  generic : Bool
  tie : Nat
  deriving DecidableEq

def keyLt (a b : Key) : Prop :=
  a.cost < b.cost ∨ (a.cost = b.cost ∧ !a.generic ∧ !b.generic ∧ a.tie < b.tie)

instance : DecidableRel keyLt := fun a b => by unfold keyLt; infer_instance

theorem keyLt_irrefl (a : Key) : ¬ keyLt a a := by
  unfold keyLt; omega

theorem keyLt_trans (a b c : Key) : keyLt a b → keyLt b c → keyLt a c := by
  unfold keyLt
  intro h1 h2
  rcases h1 with h1 | ⟨h1, ga, gb, t1⟩ <;> rcases h2 with h2 | ⟨h2, gb', gc, t2⟩
  · exact Or.inl (Nat.lt_trans h1 h2)
  · exact Or.inl (by omega)
  · exact Or.inl (by omega)
  · exact Or.inr ⟨by omega, ga, gc, Nat.lt_trans t1 t2⟩

/-- Hence overload choice under that comparator is independent of declaration order. -/
theorem overload_order_independent (l l' : List Key) (hp : l.Perm l') (x : Key) :
    x ∈ frontier keyLt l ↔ x ∈ frontier keyLt l' :=
  frontier_perm keyLt keyLt_irrefl (fun a b c => keyLt_trans a b c) l l' hp x

/-- Transitivity is needed: with a comparator where A beats B, B beats C and A ties C, the
outcome depends on the order (this is the situation the `SLANG_ASSERT(keepThisCandidate ||
!anyFiltered)` at slang-check-overload.cpp:2528 guards against). -/
def cyc : Fin 3 → Fin 3 → Prop
  | 0, 1 => True | 1, 2 => True | _, _ => False

instance : DecidableRel cyc := fun a b => by
  unfold cyc; split <;> infer_instance

theorem frontier_order_dependent_without_transitivity :
    frontier cyc [0, 1, 2] = [0, 2] ∧ frontier cyc [2, 1, 0] = [0] := by decide

/-- `CompareOverloadCandidates` returns `left->conversionCostSum - right->conversionCostSum`
computed in `unsigned` and converted to `int` (slang-check-overload.cpp:2305-2306). When the two
sums differ by 2^31 or more the sign is wrong: both candidates "beat" each other. Model only;
reaching it needs summed costs near 2^31 (for example ~23861 arguments each needing an
explicit-cost conversion). -/
def cmpU32 (l r : UInt32) : Int := (l - r).toInt32.toInt

theorem cmp_sign_wraps :
    cmpU32 0x80000000 0 < 0 ∧ cmpU32 0 0x80000000 < 0 := by decide

/-! ## 3. Signed/unsigned symmetry of the cost table -/

def flipSign : Scalar → Scalar
  | .i8 => .u8 | .i16 => .u16 | .i32 => .u32 | .i64 => .u64
  | .u8 => .i8 | .u16 => .i16 | .u32 => .i32 | .u64 => .i64
  | s => s

/-- Within one signedness the table is the same for signed and unsigned. -/
theorem cost_flip_same_sign : ∀ a b : Scalar, a.isInt → b.isInt → a.isSigned = b.isSigned →
    cost (flipSign a) (flipSign b) = cost a b := by decide

/-- Across signedness it is not, by design: same-width unsigned→signed costs 300 while
signed→unsigned costs 250 (slang-ast-support-types.h:131-138). -/
theorem cost_flip_counterexample :
    cost .i32 .u32 = 300 ∧ cost (flipSign .i32) (flipSign .u32) = 250 := by decide

/-- `bool` is classified as unsigned rank 0 (slang-embedded-core-module-source.cpp:82-86), with a
special case only for `int` (:181-184). So `bool` prefers `int` over `uint`, but `uint8_t` over
`int8_t`; with `f(int8_t)`/`f(uint8_t)` a `bool` argument picks the unsigned one. -/
theorem bool_sign_preference :
    pickVar .bool .i32 .u32 = .first ∧ pickVar .bool .i8 .u8 = .second ∧
    pickVar .bool .i64 .u64 = .second := by decide

/-- Widening is cheaper than narrowing in every same-kind pair. -/
theorem widen_cheaper : ∀ a b : Scalar, a ≠ b → kind a = kind b → b ≠ .bool → a ≠ .bool →
    (rank a > rank b ↔ cost a b < cost b a) := by decide

/-! ## 4. Spec versus implementation: which conversions are implicit -/

def allPairs : List (Scalar × Scalar) :=
  Scalar.all.flatMap fun to => Scalar.all.map fun fr => (to, fr)

/-- The implementation accepts every scalar pair implicitly; the spec lists 13 that it does not
make implicit at all (`(to, from)` pairs). They are cross-signedness widening and half→double. -/
theorem spec_not_implicit_exactly :
    allPairs.filter (fun (t, f) => !Spec.implicit t f) =
    [(.i16, .u8), (.i32, .u8), (.i32, .u16), (.i64, .u8), (.i64, .u16), (.i64, .u32),
     (.u16, .i8), (.u32, .i8), (.u32, .i16), (.u64, .i8), (.u64, .i16), (.u64, .i32),
     (.f64, .f16)] := by decide

/-- For every conversion the spec lists and does not mark as pending, the implementation emits
a warning exactly when the spec asks for one (variable initialisation, non-literal source). -/
theorem warn_agree_where_current : ∀ to fr : Scalar,
    (Spec.rule to fr).pending = none → (Spec.rule to fr).diag ≠ .notImplicit →
    ((Spec.rule to fr).diag = .warn ↔ varVerdict to fr = .warn 30081) := by decide

/-- Pending cells: the ones where the implementation already warns for a non-literal source
(integer narrowing, #10516; integer to half, #12979) and the one where it does not
(integer to float/double, #12929). -/
theorem pending_status : ∀ to fr : Scalar, (Spec.rule to fr).pending.isSome →
    (varVerdict to fr = .warn 30081 ↔
      ((Spec.rule to fr).pending = some 10516 ∨ (Spec.rule to fr).pending = some 12979)) := by
  decide

/-! ## 5. Literal fix-up never raises a cost -/

theorem cost_ge_of_int_src : ∀ to ty : Scalar, ty.isInt → to ≠ ty → cost to ty ≥ 120 := by decide

theorem litCost_le (to ty : Scalar) (v : Int) (hty : ty.isInt) :
    litCost to (.int v ty) ≤ cost to ty := by
  unfold litCost
  simp only [Lit.ty]
  by_cases h : to = ty
  · simp [h, cNone]
  · have := cost_ge_of_int_src to ty hty h
    simp only [h, ite_false]
    split
    · split
      · simp [cInRangeIntLit]; omega
      · split <;> simp [cInRangeIntLitUnsignedToSigned, cInRangeIntLitSignedToUnsigned] <;> omega
    · exact Nat.le_refl _

/-! ## 6. Common type: `unifyBaseType` agrees with `TryJoinTypes` -/

/-- The fast path's "usual arithmetic conversions" (slang-check-expr.cpp:4817) and the generic
inference join (slang-check-constraint.cpp:302) pick the same type for every scalar pair, as the
comment at slang-check-expr.cpp:4870-4871 claims. -/
theorem unify_eq_join : ∀ a b : Scalar, join a b = some (unify a b) := by decide

theorem unify_comm : ∀ a b : Scalar, unify a b = unify b a := by decide

theorem unify_assoc : ∀ a b c : Scalar, unify (unify a b) c = unify a (unify b c) := by decide

theorem unify_idem_upper : ∀ a b : Scalar, unify a (unify a b) = unify a b := by decide

/-- The fast path's operand coercions are not warning-free, contrary to the comment at
slang-check-expr.cpp:4885-4888: `int + half` coerces `int` to `half` (cost 500, 30081),
`bool + float` coerces `bool` to `float` (cost 900, 30081), and `float + double` emits 30082. -/
theorem fastpath_warns :
    binResult .add .i32 .f16 = .ty .f16 [30081] ∧
    binResult .add .bool .f32 = .ty .f32 [30081] ∧
    binResult .add .f32 .f64 = .ty .f64 [30082] := by decide

/-- All the operand pairs whose `+` warns in the model (the harness confirms each on slangc). -/
theorem add_warning_pairs :
    (allPairs.filter fun (a, b) => match binResult .add a b with
      | .ty _ ws => !ws.isEmpty | _ => false).length = 24 := by decide

/-! ## 7. Spec versus implementation: operator result types -/

/-- Where the spec gives an exact answer (both operands already of a type in the operator's
domain), the implementation disagrees in exactly these cases among `+ * / % < &`: none. -/
theorem arith_exact_agree : ∀ op ∈ [BinOp.add, .mul, .div, .rem, .lt, .band], ∀ a : Scalar,
    Spec.inDomain op a →
    binResult op a a = .ty (Spec.resultOf op a) [] := by decide

/-- `&&` on two integers: the spec says `T operator&&(T, T)` gives `T`
(expressions-operators.md:85); the implementation gives `bool` and warns on both operands. -/
theorem land_disagrees : ∀ a : Scalar, a.isInt →
    Spec.binAnswer .land a a = .exact a ∧ binResult .land a a = .ty .bool [30081, 30081] := by
  decide

/-- `bool << x`: the spec's `T operator<<(T, int)` over ILogical (which includes `bool`) gives
`bool`; the implementation's shift generic requires `__BuiltinIntegerType` and promotes to `int`. -/
theorem shl_bool_disagrees :
    Spec.binAnswer .shl .bool .i32 = .exact .bool ∧ binResult .shl .bool .i32 = .ty .i32 [] := by
  decide

/-- `int << float`: the spec converts the amount to `int` implicitly (a warned conversion);
the implementation rejects any floating-point operand of a shift (E39999). -/
theorem shl_float_amount_disagrees :
    Spec.binAnswer .shl .i32 .f32 = .exact .i32 ∧ binResult .shl .i32 .f32 = .error 39999 := by
  decide

/-! ## 8. More properties found along the way -/

/-- All widenings within one kind cost the same (150), so two widening overloads always tie:
`f(int16_t)`/`f(int)` with an `int8_t`, `f(float)`/`f(double)` with a `half`, and so on. -/
theorem widening_ties : ∀ a b c : Scalar, a ≠ .bool → kind a = kind b → kind b = kind c →
    rank a < rank b → rank b < rank c → pickVar a b c = .ambiguous := by decide

/-- Scalar-to-matrix is not the composition of the element conversion with the splat, unlike
scalar-to-vector: a widening is rejected and a narrowing is silent. -/
theorem matrix_vs_vector :
    compositeVerdict (.vec 2) .f32 .scalar .f16 = .ok ∧
    compositeVerdict (.mat 2 2) .f32 .scalar .f16 = .error 30019 ∧
    compositeVerdict (.vec 2) .f16 .scalar .f32 = .warn 30081 ∧
    compositeVerdict (.mat 2 2) .f16 .scalar .f32 = .ok ∧
    compositeVerdict (.vec 2) .i16 .scalar .i32 = .warn 30081 ∧
    compositeVerdict (.mat 2 2) .i16 .scalar .i32 = .ok := by decide

end Slang.Conv.Theorems

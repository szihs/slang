/-
Correctness of the integer and Boolean rewrites in `tryOptimizeArithmeticInst`
(`source/slang/ir-passes/slang-ir-peephole.cpp:234-362`, compiler at `986e2f3d82`), stated
against the evaluator of `Slang.IR.Eval`.

The pass replaces every use of an instruction `%r = op(a, b)` by another value `v`
(`tryReplace`, :240-262: `inst->replaceUsesWith(replacement)`). That is sound when executing
the instruction has no effect on the state and binds `%r` to the value `v` has. So each rule
is stated in two layers:

1. value layer: `evalBin op x y = .ok v` for all integer (or Boolean) operand values of one
   type, where `v` is the value of the replacement;
2. instruction layer (`stepInst_bin`): executing `%r = op(a, b)` is exactly `evalBin` on the
   operand values, with the state unchanged except for a note when the operation has an
   unspecified result (shifts, signed `MIN / -1`), which none of these rules involve.

`isZero`/`isOne` (`slang-ir-util.cpp:2481-2546`) recognise literal 0/1/false/true and vectors
of them. We state the scalar form for every width and signedness, and the vector form
(`makeVector` of literals, `MakeVectorFromScalar`) for the elementwise lifting.

Rules covered (the peephole's own order of tests in brackets):
* `add`:  x + 0 → x, 0 + x → x                                [:266-276]
* `sub`:  x - 0 → x, x - x → 0 (`emitDefaultConstruct`)        [:277-290]
* `mul`:  1 * x → x, x * 1 → x, 0 * x → 0, x * 0 → 0 (integers) [:291-309]
* `div`:  0 / x → 0 (integers), x / 1 → x                      [:310-320]
* `logicalAnd`: false && x → false, x && false → false, x && true → x, true && x → x [:321-339]
* `logicalOr`:  false || x → x, x || false → x, x || true → true, true || x → true [:340-358]

Result: every rule holds. `0 / x → 0` is a refinement, not an equality: for `x = 0` the
original is undefined behaviour (an `Err.ub`), and the rewrite gives 0
(`div_zero_left_refines`). No theorem here uses `bv_decide`, `native_decide`, `sorry` or
an axiom beyond Lean's standard three.
-/
import Slang.IR.Eval

namespace Slang.IR.Peephole

open Slang.IR

/-! ## Value layer, scalars -/

@[simp] theorem evalBin_int (op : BinOp) (w : Nat) (s : Bool) (x y : BitVec w)
    (h : op ≠ .shl ∧ op ≠ .shr) :
    evalBin op (.int w s x) (.int w s y) = intBin op w s x y := by
  cases op <;> simp_all [evalBin, liftBin, scalarBin]

theorem add_zero_right (w s) (x : BitVec w) :
    evalBin .add (.int w s x) (.int w s 0) = .ok (.int w s x) := by
  simp [intBin]

theorem add_zero_left (w s) (x : BitVec w) :
    evalBin .add (.int w s 0) (.int w s x) = .ok (.int w s x) := by
  simp [intBin]

theorem sub_zero_right (w s) (x : BitVec w) :
    evalBin .sub (.int w s x) (.int w s 0) = .ok (.int w s x) := by
  simp [intBin]

/-- `x - x` is the default value of the type (`emitDefaultConstruct`, which is 0 for integers). -/
theorem sub_self (w s) (x : BitVec w) :
    evalBin .sub (.int w s x) (.int w s x) = .ok (.int w s 0) := by
  simp [intBin]

theorem mul_one_left (w s) (x : BitVec w) :
    evalBin .mul (.int w s 1) (.int w s x) = .ok (.int w s x) := by
  simp [intBin]

theorem mul_one_right (w s) (x : BitVec w) :
    evalBin .mul (.int w s x) (.int w s 1) = .ok (.int w s x) := by
  simp [intBin]

theorem mul_zero_left (w s) (x : BitVec w) :
    evalBin .mul (.int w s 0) (.int w s x) = .ok (.int w s 0) := by
  simp [intBin]

theorem mul_zero_right (w s) (x : BitVec w) :
    evalBin .mul (.int w s x) (.int w s 0) = .ok (.int w s 0) := by
  simp [intBin]

/-- `x / 1 → x`, signed and unsigned, every width (for `w = 0`, `1 = 0` and the division is
undefined, so we need `0 < w`). -/
theorem div_one_right (w s) (x : BitVec w) (hw : 0 < w) :
    evalBin .div (.int w s x) (.int w s 1) = .ok (.int w s x) := by
  have h1 : (1 : BitVec w) ≠ 0 := by
    intro h
    have := congrArg BitVec.toNat h
    simp [Nat.ne_of_gt hw] at this
  cases s <;> simp [intBin, BitVec.sdiv_one, BitVec.udiv_one] <;> omega

/-- `0 / x → 0` when `x ≠ 0`. -/
theorem div_zero_left (w s) (x : BitVec w) (hx : x ≠ 0) :
    evalBin .div (.int w s 0) (.int w s x) = .ok (.int w s 0) := by
  cases s <;> simp [intBin, BitVec.zero_sdiv, BitVec.zero_udiv] <;> exact hx

/-- `0 / x → 0` is a refinement: whenever the original instruction has a value, the rewrite
gives the same value; when `x = 0` the original is undefined behaviour. -/
theorem div_zero_left_refines (w s) (x : BitVec w) (v : Val) :
    evalBin .div (.int w s 0) (.int w s x) = .ok v → v = .int w s 0 := by
  by_cases hx : x = 0
  · subst hx; simp [intBin]
  · rw [div_zero_left w s x hx]; intro h; cases h; rfl

theorem div_zero_left_is_ub (w s) :
    evalBin .div (.int w s 0) (.int w s 0) = .error (.ub "integer division by zero") := by
  simp [intBin]

/-! Boolean `logicalAnd` / `logicalOr` (`kIROp_And`/`kIROp_Or` are `logicalAnd`/`logicalOr`,
slang-ir-insts.lua:1698-1706). -/

@[simp] theorem evalBin_bool (op : BinOp) (a b : Bool) :
    evalBin op (.bool a) (.bool b) = scalarBin op (.bool a) (.bool b) := by
  simp [evalBin, liftBin]

theorem and_false_left (x : Bool) : evalBin .logicalAnd (.bool false) (.bool x) = .ok (.bool false) := by
  simp [scalarBin]
theorem and_false_right (x : Bool) : evalBin .logicalAnd (.bool x) (.bool false) = .ok (.bool false) := by
  simp [scalarBin]
theorem and_true_right (x : Bool) : evalBin .logicalAnd (.bool x) (.bool true) = .ok (.bool x) := by
  simp [scalarBin]
theorem and_true_left (x : Bool) : evalBin .logicalAnd (.bool true) (.bool x) = .ok (.bool x) := by
  simp [scalarBin]
theorem or_false_left (x : Bool) : evalBin .logicalOr (.bool false) (.bool x) = .ok (.bool x) := by
  simp [scalarBin]
theorem or_false_right (x : Bool) : evalBin .logicalOr (.bool x) (.bool false) = .ok (.bool x) := by
  simp [scalarBin]
theorem or_true_right (x : Bool) : evalBin .logicalOr (.bool x) (.bool true) = .ok (.bool true) := by
  simp [scalarBin]
theorem or_true_left (x : Bool) : evalBin .logicalOr (.bool true) (.bool x) = .ok (.bool true) := by
  simp [scalarBin]

/-! ## Value layer, vectors

`isZero(makeVector(0, ..., 0))` and `isZero(MakeVectorFromScalar(0))` both describe the
vector all of whose elements are 0 (`.arr (List.replicate n zero)` in the evaluator). A vector
operand `x` of type `vector<T, n>` is a list of `n` values of type `T`. -/

/-- All elements are integers of width `w` and signedness `s`. -/
def IntVec (w : Nat) (s : Bool) (xs : List Val) : Prop := ∀ v ∈ xs, ∃ x : BitVec w, v = .int w s x

theorem mapM_zip_replicate_right (g : Val × Val → Res Val) (z : Val) :
    ∀ xs : List Val, (∀ v ∈ xs, g (v, z) = .ok v) →
      (xs.zip (List.replicate xs.length z)).mapM g = .ok xs
  | [], _ => rfl
  | x :: xs, h => by
    have hx := h x (by simp)
    have ih := mapM_zip_replicate_right g z xs (fun v hv => h v (by simp [hv]))
    simp only [List.length_cons, List.replicate_succ, List.zip_cons_cons, List.mapM_cons]
    rw [hx, ih]; rfl

/-- `v + makeVector(0, ..., 0) → v` for integer vectors. -/
theorem add_zero_right_vec (w s) (xs : List Val) (hxs : IntVec w s xs) :
    evalBin .add (.arr xs) (.arr (List.replicate xs.length (.int w s 0))) = .ok (.arr xs) := by
  simp only [evalBin, liftBin, List.length_replicate, ite_true]
  rw [mapM_zip_replicate_right]
  · rfl
  · intro v hv
    obtain ⟨x, rfl⟩ := hxs v hv
    simp [scalarBin, intBin]

/-- `v * MakeVectorFromScalar(1) → v` for integer vectors. -/
theorem mul_one_right_vec (w s) (xs : List Val) (hxs : IntVec w s xs) :
    evalBin .mul (.arr xs) (.arr (List.replicate xs.length (.int w s 1))) = .ok (.arr xs) := by
  simp only [evalBin, liftBin, List.length_replicate, ite_true]
  rw [mapM_zip_replicate_right]
  · rfl
  · intro v hv
    obtain ⟨x, rfl⟩ := hxs v hv
    simp [scalarBin, intBin]

/-! ## Instruction layer -/

/-- Executing a binary instruction other than a shift, signed `div`/`irem`, on integer
operands, is `evalBin` on the operand values and leaves the state unchanged: no store
access, no output, no note. Together with a value-layer theorem `evalBin op x y = .ok v`,
it says that `%r = op(a, b)` binds `%r` to `v` and does nothing else, which is what
`replaceUsesWith` needs. -/
theorem stepInst_bin (c : Ctx) (env : Env) (st : St) (r : Option String) (ty : Ty)
    (op : BinOp) (a b : Operand) (w : Nat) (s : Bool) (x y : BitVec w)
    (hop : op ≠ .shl ∧ op ≠ .shr ∧ ((op = .div ∨ op = .irem) → s = false))
    (ha : evalOperand c env a = .ok (.int w s x)) (hb : evalOperand c env b = .ok (.int w s y)) :
    stepInst c env { res := r, ty := ty, op := .bin op, args := [a, b] } st
      = (evalBin op (.int w s x) (.int w s y)).map (fun v => (some v, st)) := by
  obtain ⟨h1, h2, h3⟩ := hop
  have hn : binNote? op (.int w s x) (.int w s y) = none := by
    cases op <;> simp_all [binNote?]
  simp only [stepInst, ha, hb, bind, Except.bind, pure, Except.pure, hn]
  cases evalBin op (.int w s x) (.int w s y) <;> rfl

/-- Signed `div`/`irem` too, as long as the operands are not `MIN` and `-1`. -/
theorem stepInst_bin_signed (c : Ctx) (env : Env) (st : St) (r : Option String) (ty : Ty)
    (op : BinOp) (a b : Operand) (w : Nat) (s : Bool) (x y : BitVec w)
    (hop : op ≠ .shl ∧ op ≠ .shr) (hmin : ¬ (x = BitVec.intMin w ∧ y = -1))
    (ha : evalOperand c env a = .ok (.int w s x)) (hb : evalOperand c env b = .ok (.int w s y)) :
    stepInst c env { res := r, ty := ty, op := .bin op, args := [a, b] } st
      = (evalBin op (.int w s x) (.int w s y)).map (fun v => (some v, st)) := by
  obtain ⟨h1, h2⟩ := hop
  have hn : binNote? op (.int w s x) (.int w s y) = none := by
    cases op <;> cases s <;> simp_all [binNote?]
  simp only [stepInst, ha, hb, bind, Except.bind, pure, Except.pure, hn]
  cases evalBin op (.int w s x) (.int w s y) <;> rfl

/-- Headline instance: `%r = add(a, b)` with `b` evaluating to 0 binds `%r` to the value of
`a` and leaves the state alone, for every context, environment, state, width, signedness. -/
theorem step_add_zero_right (c : Ctx) (env : Env) (st : St) (r : Option String) (ty : Ty)
    (a b : Operand) (w : Nat) (s : Bool) (x : BitVec w)
    (ha : evalOperand c env a = .ok (.int w s x)) (hb : evalOperand c env b = .ok (.int w s 0)) :
    stepInst c env { res := r, ty := ty, op := .bin .add, args := [a, b] } st
      = .ok (some (.int w s x), st) := by
  rw [stepInst_bin c env st r ty .add a b w s x 0 (by simp) ha hb, add_zero_right]; rfl

/-- `%r = sub(a, a)` binds `%r` to 0 (the `defaultConstruct` the peephole emits). -/
theorem step_sub_self (c : Ctx) (env : Env) (st : St) (r : Option String) (ty : Ty)
    (a : Operand) (w : Nat) (s : Bool) (x : BitVec w)
    (ha : evalOperand c env a = .ok (.int w s x)) :
    stepInst c env { res := r, ty := ty, op := .bin .sub, args := [a, a] } st
      = .ok (some (.int w s 0), st) := by
  rw [stepInst_bin c env st r ty .sub a a w s x x (by simp) ha ha, sub_self]; rfl

/-- The `emitDefaultConstruct` the peephole uses for `x - x` is the zero the evaluator gives
`defaultConstruct` of an integer type. -/
theorem defaultConstruct_int (c : Ctx) (env : Env) (st : St) (r : Option String) (w s) :
    stepInst c env { res := r, ty := .int w s, op := .defaultConstruct, args := [] } st
      = .ok (some (.int w s 0), st) := by
  simp [stepInst, zeroOf, pure, Except.pure]

/-- `%r = div(a, b)` with `b` evaluating to 1 binds `%r` to `a`, signed or unsigned, for
every width of at least 2 (Slang's integer types are 8, 16, 32, 64 bits wide). At width 1
the signed case is `MIN / -1`, since `1 = -1` there, and the evaluator records an
unspecified-behaviour note, so the state is not unchanged. -/
theorem step_div_one (c : Ctx) (env : Env) (st : St) (r : Option String) (ty : Ty)
    (a b : Operand) (w : Nat) (s : Bool) (x : BitVec w) (hw : 1 < w)
    (ha : evalOperand c env a = .ok (.int w s x)) (hb : evalOperand c env b = .ok (.int w s 1)) :
    stepInst c env { res := r, ty := ty, op := .bin .div, args := [a, b] } st
      = .ok (some (.int w s x), st) := by
  have hmin : ¬ (x = BitVec.intMin w ∧ (1 : BitVec w) = -1) := by
    rintro ⟨-, h⟩
    have := congrArg BitVec.toNat h
    have h4 : 4 ≤ 2 ^ w := by
      have := Nat.pow_le_pow_right (by decide : 0 < 2) hw
      simpa using this
    have h1 : (1 : BitVec w).toNat = 1 := by
      simp; omega
    rw [BitVec.toNat_neg, h1, Nat.mod_eq_of_lt (by omega : 2 ^ w - 1 < 2 ^ w)] at this
    omega
  rw [stepInst_bin_signed c env st r ty .div a b w s x 1 (by simp) hmin ha hb,
    div_one_right w s x (by omega)]; rfl

end Slang.IR.Peephole

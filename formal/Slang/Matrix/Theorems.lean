import Slang.Matrix.Model

/-!
# Facts about the vector and matrix model

Each theorem is a statement one of the documents makes, or relies on, about
Slang vectors and matrices; the docstring names the line.
-/

namespace Slang.Matrix
open Mat Vec

/-- Transposing twice gives the matrix back. -/
theorem transpose_transpose {α r c} (m : Mat α r c) : transpose (transpose m) = m := rfl

/-- `docs/user-guide/a1-01-matrix-layout.md:36`: `mul(v, m) == mul(transpose(m), v)`. -/
theorem mulVM_eq_mulMV_transpose {k c : Nat} (v : Vec Int k) (m : Mat Int k c) :
    mulVM v m = mulMV (transpose m) v := by
  funext j
  exact sumFin_congr (fun t => Int.mul_comm _ _)

/-- `docs/user-guide/a1-01-matrix-layout.md:37`: `mul(m, v) == mul(v, transpose(m))`. -/
theorem mulMV_eq_mulVM_transpose {r k : Nat} (m : Mat Int r k) (v : Vec Int k) :
    mulMV m v = mulVM v (transpose m) := by
  funext i
  exact sumFin_congr (fun t => Int.mul_comm _ _)

/-- The transpose of a product is the product of the transposes, reversed.
This is what lets a target that stores Slang rows as its columns emit
`mul(A, B)` as `B * A` (spec `types-vector-and-matrix.md:215-236`). -/
theorem transpose_mul {r k c : Nat} (a : Mat Int r k) (b : Mat Int k c) :
    transpose (mul a b) = mul (transpose b) (transpose a) := by
  funext j i
  exact sumFin_congr (fun t => Int.mul_comm _ _)

/-- `mul(M, v)` is `mul(M, N)` with `v` as an `N`×1 matrix (spec `:157-158`). -/
theorem mulMV_as_column {r k : Nat} (m : Mat Int r k) (v : Vec Int k) (i : Fin r) :
    mulMV m v i = mul m (fun t (_ : Fin 1) => v t) i 0 := rfl

/-- `mul(v, M)` is `mul(N, M)` with `v` as a 1×`N` matrix (spec `:155-156`). -/
theorem mulVM_as_row {k c : Nat} (v : Vec Int k) (m : Mat Int k c) (j : Fin c) :
    mulVM v m j = mul (fun (_ : Fin 1) t => v t) m 0 j := rfl

/-- `dot(a, b)` is `mul(a, b)` with a row and a column vector. -/
theorem dot_eq_mulVM {n : Nat} (a b : Vec Int n) :
    dot a b = mulVM a (fun t (_ : Fin 1) => b t) 0 := rfl

/-- Element-wise `*` commutes, unlike `mul` (spec `:151`, `:160`). -/
theorem elementwise_mul_comm {r c : Nat} (a b : Mat Int r c) :
    map2 (· * ·) a b = map2 (· * ·) b a := by
  funext i j; exact Int.mul_comm _ _

/-- A 2×2 example where `mul` and element-wise `*` differ, and `mul` does not
commute, so confusing them changes values. -/
theorem mul_ne_elementwise :
    let a : Mat Int 2 2 := ofRowMajor 2 2 0 [1, 2, 3, 4]
    let b : Mat Int 2 2 := ofRowMajor 2 2 0 [5, 6, 7, 8]
    mul a b 0 0 = 19 ∧ map2 (· * ·) a b 0 0 = 5 ∧ mul b a 0 0 = 23 := by
  decide

/-- Spec `:189-192`: column-major layout of `m` is row-major layout of its transpose. -/
theorem flatCol_eq_flatRow_transpose {α r c} (m : Mat α r c) :
    flatCol m = flatRow (transpose m) := rfl

/-- The swizzle `.yx` on a 4-component row. -/
def yx : Fin 2 → Fin 4 := fun t => if t.val = 0 then 1 else 0

/-- The spec's example at `types-vector-and-matrix.md:134-144`. -/
theorem spec_row_access_example :
    let v : Mat Int 3 4 := ofRowMajor 3 4 0 [1,2,3,4, 5,6,7,8, 9,10,11,12]
    v 1 2 = 7 ∧ v 1 3 = 8 ∧ (row v 2 0, row v 2 1, row v 2 2, row v 2 3) = (9, 10, 11, 12)
      ∧ (swizzle (row v 0) yx 0, swizzle (row v 0) yx 1) = (2, 1) := by
  decide

/-- Constructing from scalars and reading back gives the scalars, row by row. -/
theorem flatRow_ofRowMajor_2x3 (a b c d e f : Int) :
    flatRow (ofRowMajor 2 3 0 [a, b, c, d, e, f]) = [a, b, c, d, e, f] := rfl

/-- `float2x2` ↔ `float4` (`expressions-conversions.md:168-171`) round-trips. -/
theorem ofVec4_toVec4 {α} (m : Mat α 2 2) : ofVec4 (toVec4 m) = m := by
  funext i j
  simp only [ofVec4, toVec4]
  congr 1 <;> apply Fin.ext <;> simp <;> omega

theorem toVec4_ofVec4 {α} (v : Vec α 4) : toVec4 (ofVec4 v) = v := by
  funext k
  simp only [ofVec4, toVec4]
  congr 1; apply Fin.ext; simp; omega

/-- A swizzle write followed by the same swizzle read returns what was written,
when the components are distinct (spec `types-vector-and-matrix.md:30`). -/
theorem swizzle_set_get {α n k} (v : Vec α n) (idx : Fin k → Fin n)
    (hinj : ∀ a b, idx a = idx b → a = b) (w : Vec α k) :
    swizzle (swizzleSet v idx w) idx = w := by
  funext t
  simp only [swizzle, swizzleSet, findIdx]
  have hmem : t ∈ List.finRange k := List.mem_finRange t
  cases h : (List.finRange k).find? (fun s => idx s == idx t) with
  | none =>
    rw [List.find?_eq_none] at h
    have := h t hmem
    simp at this
  | some s =>
    have hs := List.find?_some h
    simp at hs
    rw [hinj s t hs]

/-- A swizzle write leaves every component it does not name unchanged. -/
theorem swizzle_set_other {α n k} (v : Vec α n) (idx : Fin k → Fin n) (w : Vec α k)
    (i : Fin n) (hi : ∀ t, idx t ≠ i) : swizzleSet v idx w i = v i := by
  simp only [swizzleSet, findIdx]
  cases h : (List.finRange k).find? (fun s => idx s == i) with
  | none => rfl
  | some s =>
    have hs := List.find?_some h
    simp at hs
    exact absurd hs (hi s)

/-- With a repeated component the write is not determined by the read: the
write `v.xx = (1, 2)` reads back as `(1, 1)` in this model (first wins), which
is why the spec forbids it. -/
theorem swizzle_set_duplicate :
    let v : Vec Int 2 := fun _ => 0
    let xx : Fin 2 → Fin 2 := fun _ => 0
    let w : Vec Int 2 := fun t => if t.val = 0 then 1 else 2
    swizzle (swizzleSet v xx w) xx 1 = 1 := by decide

/-- `m[i] = v` then `m[i]` reads `v`. -/
theorem setRow_row {α r c} (m : Mat α r c) (i : Fin r) (v : Vec α c) :
    row (setRow m i v) i = v := by
  funext j; simp [row, setRow]

/-- `m[i][j] = x` changes exactly one element. -/
theorem setElem_get {α r c} (m : Mat α r c) (i i' : Fin r) (j j' : Fin c) (x : α) :
    setElem m i j x i' j' = if i' = i ∧ j' = j then x else m i' j' := rfl

/-- Transposing does not change a 2×2 determinant. -/
theorem det2_transpose (m : Mat Int 2 2) : det2 (transpose m) = det2 m := by
  simp only [det2, transpose]; grind

/-- Transposing does not change a 3×3 determinant. -/
theorem det3_transpose (m : Mat Int 3 3) : det3 (transpose m) = det3 m := by
  simp only [det3, transpose]; grind

/-- The 2×2 determinant is multiplicative. -/
theorem det2_mul (a b : Mat Int 2 2) : det2 (mul a b) = det2 a * det2 b := by
  simp only [det2, mul, sumFin, List.finRange, List.ofFn, Fin.foldr, Fin.foldr.loop]
  simp
  grind

theorem det2_ident : det2 (ident 2) = 1 := by decide
theorem det3_ident : det3 (ident 3) = 1 := by decide
theorem det4_ident : det4 (ident 4) = 1 := by decide

end Slang.Matrix

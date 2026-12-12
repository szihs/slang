/-!
# Slang vectors and matrices: the typed model

A `Vec α n` is a function from component index to value and a `Mat α r c` is a
function from (row, column) to value, so equal values are equal functions and
proofs go by `funext`.  The operations follow the documents:

* `types-vector-and-matrix.md:124-144` (spec): `m[r]` is row `r`, `m[r][c]` is
  the element at row `r`, column `c`; constructors from scalars fill rows first
  (`:134-138`).
* `types-vector-and-matrix.md:153-158` (spec) and
  `docs/user-guide/a1-01-matrix-layout.md:27-37`: `mul(M, N)` is the matrix
  product, `mul(v, M)` treats `v` as a row vector, `mul(M, v)` as a column vector.
* `types-vector-and-matrix.md:151, :160` (spec): every other binary operator,
  `*` included, is element-wise.
* `types-vector-and-matrix.md:189-192` (spec): row-major layout stores the rows
  one after the other; column-major stores the rows of the transpose.
* `expressions-member-access.md:46-71` (spec): swizzles.

Element arithmetic is over `Int`; `Slang.Matrix.Eval` normalises each result to
the element type (32-bit wrap for `int`/`uint`, exact small integers for
`float`, 0/1 for `bool`).
-/

namespace Slang.Matrix

/-- A vector of `n` components. -/
abbrev Vec (α : Type) (n : Nat) := Fin n → α

/-- A matrix of `r` rows and `c` columns, indexed `(row, column)`. -/
abbrev Mat (α : Type) (r c : Nat) := Fin r → Fin c → α

/-- The sum of `f i` over every `i : Fin n`, as a fold in index order. -/
def sumFin {n : Nat} (f : Fin n → Int) : Int :=
  (List.finRange n).foldr (fun i acc => f i + acc) 0

theorem sumFin_congr {n : Nat} {f g : Fin n → Int} (h : ∀ i, f i = g i) :
    sumFin f = sumFin g := by
  have : f = g := funext h
  subst this; rfl

namespace Mat

/-- `m[r]`: row `r` as a vector. -/
def row {α r c} (m : Mat α r c) (i : Fin r) : Vec α c := m i

/-- Column `j` as a vector (not a Slang operator; used in statements). -/
def col {α r c} (m : Mat α r c) (j : Fin c) : Vec α r := fun i => m i j

/-- `transpose(m)`. -/
def transpose {α r c} (m : Mat α r c) : Mat α c r := fun j i => m i j

/-- `mul(A, B)`: the matrix product of an `r`×`k` and a `k`×`c` matrix. -/
def mul {r k c : Nat} (a : Mat Int r k) (b : Mat Int k c) : Mat Int r c :=
  fun i j => sumFin (fun t => a i t * b t j)

/-- `mul(M, v)`: `v` is a column vector (spec `:157-158`). -/
def mulMV {r k : Nat} (a : Mat Int r k) (v : Vec Int k) : Vec Int r :=
  fun i => sumFin (fun t => a i t * v t)

/-- `mul(v, M)`: `v` is a row vector (spec `:155-156`). -/
def mulVM {k c : Nat} (v : Vec Int k) (b : Mat Int k c) : Vec Int c :=
  fun j => sumFin (fun t => v t * b t j)

/-- An element-wise binary operator (spec `:151`). -/
def map2 {α β γ r c} (f : α → β → γ) (a : Mat α r c) (b : Mat β r c) : Mat γ r c :=
  fun i j => f (a i j) (b i j)

/-- A unary operator applied to every element (spec `:149`). -/
def map {α β r c} (f : α → β) (a : Mat α r c) : Mat β r c := fun i j => f (a i j)

/-- The matrix whose row-major element sequence is `l` (constructor from
scalars, spec `:134-138`); missing elements read as `d`. -/
def ofRowMajor {α} (r c : Nat) (d : α) (l : List α) : Mat α r c :=
  fun i j => l.getD (i.val * c + j.val) d

/-- The elements row by row: what row-major layout stores (spec `:189`). -/
def flatRow {α r c} (m : Mat α r c) : List α :=
  (List.finRange r).flatMap (fun i => (List.finRange c).map (fun j => m i j))

/-- The elements column by column: what column-major layout stores (spec `:191-192`). -/
def flatCol {α r c} (m : Mat α r c) : List α :=
  (List.finRange c).flatMap (fun j => (List.finRange r).map (fun i => m i j))

/-- The top-left `r'`×`c'` part: the cast `(float3x3)m4` (HLSL truncation). -/
def truncate {α r c} (r' c' : Nat) (hr : r' ≤ r) (hc : c' ≤ c) (m : Mat α r c) : Mat α r' c' :=
  fun i j => m ⟨i.val, by omega⟩ ⟨j.val, by omega⟩

/-- `m` with row `i` replaced by `v` (`m[i] = v`). -/
def setRow {α r c} (m : Mat α r c) (i : Fin r) (v : Vec α c) : Mat α r c :=
  fun i' j => if i' = i then v j else m i' j

/-- `m` with the element at `(i, j)` replaced by `x` (`m[i][j] = x`). -/
def setElem {α r c} (m : Mat α r c) (i : Fin r) (j : Fin c) (x : α) : Mat α r c :=
  fun i' j' => if i' = i ∧ j' = j then x else m i' j'

/-- `matrix<T,2,2>` from `vector<T,4>`: elements 0,1 are row 0, 2,3 are row 1
(`expressions-conversions.md:168-171`). -/
def ofVec4 {α} (v : Vec α 4) : Mat α 2 2 := fun i j => v ⟨i.val * 2 + j.val, by omega⟩

/-- `vector<T,4>` from `matrix<T,2,2>` (same mapping). -/
def toVec4 {α} (m : Mat α 2 2) : Vec α 4 :=
  fun k => m ⟨k.val / 2, by omega⟩ ⟨k.val % 2, by omega⟩

/-- `determinant` of a 2×2 matrix. -/
def det2 (m : Mat Int 2 2) : Int := m 0 0 * m 1 1 - m 0 1 * m 1 0

/-- `determinant` of a 3×3 matrix (cofactor expansion along row 0). -/
def det3 (m : Mat Int 3 3) : Int :=
  m 0 0 * (m 1 1 * m 2 2 - m 1 2 * m 2 1)
  - m 0 1 * (m 1 0 * m 2 2 - m 1 2 * m 2 0)
  + m 0 2 * (m 1 0 * m 2 1 - m 1 1 * m 2 0)

/-- The 3×3 minor of a 4×4 matrix without row 0 and column `j`. -/
def minor4 (m : Mat Int 4 4) (j : Fin 4) : Mat Int 3 3 :=
  fun a b => m ⟨a.val + 1, by omega⟩ ⟨if b.val < j.val then b.val else b.val + 1, by split <;> omega⟩

/-- `determinant` of a 4×4 matrix (cofactor expansion along row 0). -/
def det4 (m : Mat Int 4 4) : Int :=
  m 0 0 * det3 (minor4 m 0) - m 0 1 * det3 (minor4 m 1)
  + m 0 2 * det3 (minor4 m 2) - m 0 3 * det3 (minor4 m 3)

/-- The identity matrix. -/
def ident (n : Nat) : Mat Int n n := fun i j => if i = j then 1 else 0

end Mat

namespace Vec

/-- `dot(a, b)`. -/
def dot {n} (a b : Vec Int n) : Int := sumFin (fun i => a i * b i)

/-- A swizzle read `v.xzy`: component `k` of the result is `v (idx k)`.
Scalars are 1-component vectors here (`s.xxx`). -/
def swizzle {α n k} (v : Vec α n) (idx : Fin k → Fin n) : Vec α k := fun t => v (idx t)

/-- The first `t` with `idx t = i`, if any. -/
def findIdx {n k} (idx : Fin k → Fin n) (i : Fin n) : Option (Fin k) :=
  (List.finRange k).find? (fun t => idx t == i)

/-- A swizzle write `v.xz = w`: component `idx t` gets `w t`; the others keep
their value.  The spec requires distinct components (`types-vector-and-matrix.md:30`). -/
def swizzleSet {α n k} (v : Vec α n) (idx : Fin k → Fin n) (w : Vec α k) : Vec α n :=
  fun i => match findIdx idx i with
    | some t => w t
    | none => v i

/-- `v` with component `i` replaced by `x` (`v[i] = x`). -/
def set {α n} (v : Vec α n) (i : Fin n) (x : α) : Vec α n := fun i' => if i' = i then x else v i'

end Vec

end Slang.Matrix

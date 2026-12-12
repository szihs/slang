/-
A transcription of the std140 and std430 layout rules from the OpenGL 4.6 Core
Profile specification (May 5, 2022), section 7.6.2.2 "Standard Uniform Block
Layout", and the std430 paragraph that follows its ten rules.

The text does not define a "size" for a member. It defines, for each member, a
base alignment, an aligned offset (the base offset rounded up to the base
alignment), and the "last basic machine unit consumed"; the next member's base
offset is that unit plus one, rounded up to the previous member's base
alignment after an array (rule 4), a matrix (rules 5-8, which defer to rule 4)
or a structure (rule 9). We therefore describe each member by

* `align`: its base alignment,
* `extent`: the number of bytes from its aligned offset to the last basic
  machine unit it consumes, plus one,
* `roundsNext`: whether the following member's base offset is rounded up to
  `align` (rules 4 to 10).

std430: "identical to ... std140, except that the base alignment and stride of
arrays of scalars and vectors in rule 4 and of structures in rule 9 are not
rounded up a multiple of the base alignment of a vec4."

Where the text is silent or open, the choice made here:

* Arrays of arrays (GLSL 4.30 and later) are not covered by any rule. We read
  an array whose element is an array like rule 10 reads an array of
  structures: elements in order, each next element's base offset rounded up to
  the element's base alignment, so the stride is `roundUp(extent, align)`.
* Rules 6 and 8 store an array of `S` matrices "identically to a row of S x C
  column vectors": we read "row" as "array", as rule 4 requires.
* Whether the std430 exception reaches matrices: rules 5 and 7 store a matrix
  "according to rule (4)", so the exception for "arrays of scalars and
  vectors in rule 4" applies to the column (or row) vectors of a matrix. The
  other reading (a std430 matrix keeps vec4-rounded columns) is
  `Reading.matrixKeepsVec4`; see `KhronosThm` for where the two differ.
* A one-component "vector" is not a GLSL type; we give it rule 1.
-/
import Slang.Layout.Basic

namespace Slang.Layout.Khronos

/-- The two storage layouts. -/
inductive Std where
  | std140 | std430
deriving Repr, DecidableEq

/-- The two readings of whether the std430 exception reaches matrix columns. -/
inductive Reading where
  | matrixFollowsRule4 | matrixKeepsVec4
deriving Repr, DecidableEq

/-- What the text determines for a member of a given type. -/
structure Member where
  align : Nat
  extent : Nat
  roundsNext : Bool
deriving Repr, DecidableEq, Inhabited

/-- "rounded up to the base alignment of a vec4" (16 bytes), which std430
omits for arrays of scalars and vectors (rule 4) and structures (rule 9). -/
def vec4Round (std : Std) (a : Nat) : Nat :=
  match std with
  | .std140 => alignUp a 16
  | .std430 => a

/-- The basic machine units a component consumes. A `bool` consumes four. -/
def units (s : Scalar) : Nat := scalarSize 4 s

/-- Rule 1: a scalar consuming `N` units has base alignment `N`.
Rule 2: a two- or four-component vector of `N`-unit components has base
alignment `2N` or `4N`. Rule 3: a three-component vector has `4N`. -/
def vector (s : Scalar) (n : Nat) : Member :=
  let N := units s
  ⟨if n == 3 then 4 * N else n * N, n * N, false⟩

/-- Rule 4: an array of `count` scalars or vectors `e`. The base alignment and
the stride are the element's base alignment, rounded up to a vec4 under
std140. The member following the array is rounded up to that alignment. -/
def arrayOfVectors (std : Std) (e : Member) (count : Nat) : Member :=
  let a := vec4Round std e.align
  ⟨a, a * (count - 1) + e.extent, true⟩

/-- Rules 5 and 7: a matrix is stored as an array of `count` vectors of
`comps` components, according to rule 4. Rules 6 and 8: an array of `S`
matrices is an array of `S * count` such vectors. `reading` selects whether
the std430 exception reaches the vectors of a matrix. -/
def matrixVectors (std : Std) (reading : Reading) (s : Scalar) (comps count : Nat) : Member :=
  let std' := if reading == .matrixKeepsVec4 then Std.std140 else std
  arrayOfVectors std' (vector s comps) count

/-- Rules 9 and 10, and arrays of arrays: the stride of an array of
structures (or arrays) is the distance from one element's aligned offset to
the next, `roundUp(extent, align)`. -/
def arrayOfComposites (e : Member) (count : Nat) : Member :=
  ⟨e.align, alignUp e.extent e.align * (count - 1) + e.extent, true⟩

/-- The aligned offsets of the members of a structure: the base offset of the
first member is the structure's aligned offset (0 here); every other member's
base offset is the previous member's last unit plus one, rounded up to the
previous member's base alignment when rules 4 to 10 say so; each member is
stored at its base offset rounded up to its own base alignment. -/
def memberOffsets : (base : Nat) → (prevRounds : Bool) → (prevAlign : Nat) → List Member → List Nat
  | _, _, _, [] => []
  | base, pr, pa, m :: ms =>
      let b := if pr then alignUp base pa else base
      let off := alignUp b m.align
      off :: memberOffsets (off + m.extent) m.roundsNext m.align ms

/-- One past the last unit the last member consumes. -/
def membersEnd : (base : Nat) → (prevRounds : Bool) → (prevAlign : Nat) → List Member → Nat
  | base, _, _, [] => base
  | base, pr, pa, m :: ms =>
      let b := if pr then alignUp base pa else base
      let off := alignUp b m.align
      membersEnd (off + m.extent) m.roundsNext m.align ms

/-- "the largest base alignment value of any of its members" -/
def largestAlign : List Member → Nat
  | [] => 0
  | m :: ms => max m.align (largestAlign ms)

/-- Rule 9: a structure's base alignment is its largest member base
alignment, rounded up to a vec4 under std140; its members are laid out from
its aligned offset; the member following it is rounded up. -/
def structOf (std : Std) (ms : List Member) : Member :=
  ⟨vec4Round std (largestAlign ms), membersEnd 0 false 0 ms, true⟩

mutual
/-- The member description of a Slang type. `colMajor` selects rule 5 (a
column-major matrix: `cols` column vectors of `rows` components) or rule 7 (a
row-major matrix: `rows` row vectors of `cols` components). -/
def layout (std : Std) (reading : Reading) (colMajor : Bool) : Ty → Member
  | .scalar s => vector s 1
  | .vector s n => vector s n
  | .matrix s rows cols =>
      if colMajor then matrixVectors std reading s rows cols
      else matrixVectors std reading s cols rows
  | .array e n =>
      match e with
      | .scalar s => arrayOfVectors std (vector s 1) n
      | .vector s k => arrayOfVectors std (vector s k) n
      | .matrix s rows cols =>
          -- rules 6 and 8: S x C vectors
          if colMajor then matrixVectors std reading s rows (n * cols)
          else matrixVectors std reading s cols (n * rows)
      | _ => arrayOfComposites (layout std reading colMajor e) n
  | .struct fs => structOf std (layoutFields std reading colMajor fs)
def layoutFields (std : Std) (reading : Reading) (colMajor : Bool) : List Ty → List Member
  | [] => []
  | f :: fs => layout std reading colMajor f :: layoutFields std reading colMajor fs
end

/-- The aligned offsets of the members of a block (a structure at offset 0). -/
def structOffsets (std : Std) (reading : Reading) (colMajor : Bool) (fs : List Ty) : List Nat :=
  memberOffsets 0 false 0 (layoutFields std reading colMajor fs)

/-- The stride of an array whose element type is `e`. -/
def arrayStride (std : Std) (reading : Reading) (colMajor : Bool) (e : Ty) : Nat :=
  let l := layout std reading colMajor (.array e 2)
  l.extent - (layout std reading colMajor e).extent

end Slang.Layout.Khronos

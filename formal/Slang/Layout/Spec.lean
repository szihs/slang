/-
A transcription of the "Memory Layout" sections of the Slang specification
(shader-slang/spec at 969c10a):

* `types-fundamental.md`, "Alignment and data layout"
* `types-vector-and-matrix.md`, "Memory Layout" (twice)
* `types-array.md`, "Memory Layout"
* `types-struct.md`, "Memory Layout"

The struct section states the natural layout twice: once as a list of rules
(the "prose") and once as a numbered algorithm. Both are transcribed, because
they do not say the same thing; see `Slang.Layout.Theorems`.

The spec leaves two things to the target: the size of `bool`, and the
alignment of a vector. Both are parameters here.
-/
import Slang.Layout.Basic

namespace Slang.Layout.Spec

/-- The three layouts the spec defines. -/
inductive Rule where
  | natural | cStyle | d3dConstantBuffer
deriving Repr, DecidableEq

/-- Which of the two statements of the natural struct layout to follow. -/
inductive Reading where
  | prose | algorithm
deriving Repr, DecidableEq

/-- What the spec leaves to the target. -/
structure Target where
  boolSize : Nat
  /-- Alignment of `vector<T, N>` from the alignment of `T` and `N`. The spec
  requires a value from `align T` to `N * align T`. -/
  vectorAlign : Nat → Nat → Nat

/-- The choice every Slang layout that the spec names makes today: a vector
is aligned like its element. -/
def elementAligned : Target := ⟨4, fun a _ => a⟩

/-! ### Structs: the prose

"The offset of the first data item is 0. The offset of the Nth data item is
the offset+size of the previous item rounded up to the alignment of the item."
-/

def proseOffsets : Nat → List SizeAlign → List Nat
  | _, [] => []
  | cur, f :: fs =>
      let pos := alignUp cur f.align
      pos :: proseOffsets (pos + f.size) fs

def proseEnd : Nat → List SizeAlign → Nat
  | cur, [] => cur
  | cur, f :: fs => proseEnd (alignUp cur f.align + f.size) fs

/-- "The alignment of a structure is the maximum of 1, alignment of any member". -/
def maxAlign : List SizeAlign → Nat
  | [] => 1
  | f :: fs => max f.align (maxAlign fs)

def proseStruct (fields : List SizeAlign) : StructLayout :=
  { offsets := proseOffsets 0 fields
    total := ⟨proseEnd 0 fields, maxAlign fields⟩ }

/-! ### Structs: the algorithm

1. Initialize `size` and `alignment` to zero and one.
2. For each field `f`:
   1. Update `alignment` to the maximum of `alignment` and the alignment of `f`.
   2. Set `size` to the smallest multiple of `alignment` not less than `size`.
   3. Set the offset of `f` to `size`.
   4. Add the size of `f` to `size`.
-/

def algorithmFields : SizeAlign → List SizeAlign → List Nat × SizeAlign
  | s, [] => ([], s)
  | s, f :: fs =>
      let a := max s.align f.align
      let pos := alignUp s.size a
      let (offs, s') := algorithmFields ⟨pos + f.size, a⟩ fs
      (pos :: offs, s')

def algorithmStruct (fields : List SizeAlign) : StructLayout :=
  let (offs, s) := algorithmFields ⟨0, 1⟩ fields
  { offsets := offs, total := s }

/-! ### Structs: the D3D constant buffer rule

"If a data member crosses a 16-byte boundary and its offset is not aligned by
16, the offset is rounded up to the next multiple of 16."
-/

def crosses16 (off size : Nat) : Bool :=
  size != 0 && off / 16 != (off + size - 1) / 16

def d3dPlace (cur : Nat) (f : SizeAlign) : Nat :=
  let pos := alignUp cur f.align
  if crosses16 pos f.size && pos % 16 != 0 then alignUp pos 16 else pos

def d3dOffsets : Nat → List SizeAlign → List Nat
  | _, [] => []
  | cur, f :: fs =>
      let pos := d3dPlace cur f
      pos :: d3dOffsets (pos + f.size) fs

def d3dEnd : Nat → List SizeAlign → Nat
  | cur, [] => cur
  | cur, f :: fs => d3dEnd (d3dPlace cur f + f.size) fs

/-- The struct layout the spec gives for a rule. -/
def structOf (rule : Rule) (reading : Reading) (fields : List SizeAlign) : StructLayout :=
  match rule with
  | .natural =>
      match reading with
      | .prose => proseStruct fields
      | .algorithm => algorithmStruct fields
  | .cStyle =>
      -- "the structure size is rounded up to the structure alignment"
      let s := match reading with
        | .prose => proseStruct fields
        | .algorithm => algorithmStruct fields
      { s with total := ⟨alignUp s.total.size s.total.align, s.total.align⟩ }
  | .d3dConstantBuffer =>
      -- "The minimum alignment is 16."
      { offsets := d3dOffsets 0 fields
        total := ⟨d3dEnd 0 fields, max 16 (maxAlign fields)⟩ }

/-- The array layout the spec gives for a rule (`types-array.md`). -/
def arrayOf (rule : Rule) (elem : SizeAlign) (count : Nat) : SizeAlign :=
  let stride := elem.stride
  match rule with
  | .natural => ⟨if count == 0 then 0 else elem.size + (count - 1) * stride, elem.align⟩
  -- "differs from the natural layout in that the array size is N times the
  -- element stride"
  | .cStyle | .d3dConstantBuffer => ⟨count * stride, elem.align⟩

mutual
def layout (t : Target) (rule : Rule) (reading : Reading) (colMajor : Bool) : Ty → SizeAlign
  | .scalar s => scalarLayout t.boolSize s
  | .vector s n =>
      let e := scalarLayout t.boolSize s
      ⟨e.size * n, t.vectorAlign e.align n⟩
  | .matrix s rows cols =>
      let e := scalarLayout t.boolSize s
      -- row-major: an R-element array of vector<T,C>; column-major: the transpose
      let (major, minor) := if colMajor then (cols, rows) else (rows, cols)
      arrayOf rule ⟨e.size * minor, t.vectorAlign e.align minor⟩ major
  | .array e n => arrayOf rule (layout t rule reading colMajor e) n
  | .struct fs => (structOf rule reading (layoutFields t rule reading colMajor fs)).total
def layoutFields (t : Target) (rule : Rule) (reading : Reading) (colMajor : Bool) :
    List Ty → List SizeAlign
  | [] => []
  | f :: fs => layout t rule reading colMajor f :: layoutFields t rule reading colMajor fs
end

def structLayout (t : Target) (rule : Rule) (reading : Reading) (colMajor : Bool)
    (fields : List Ty) : StructLayout :=
  structOf rule reading (layoutFields t rule reading colMajor fields)

end Slang.Layout.Spec

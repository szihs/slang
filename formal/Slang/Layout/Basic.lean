/-
Shared vocabulary for the layout models: sizes, alignments, and the types
whose layout we describe.

Three models are built on top of this file:

* `Slang.Layout.IR`       transcribes `source/slang/ir/slang-ir-layout.cpp`
* `Slang.Layout.FrontEnd` transcribes the rules classes in
                          `source/slang/layout-and-binding/slang-type-layout.cpp`
* `Slang.Layout.Spec`     transcribes the "Memory Layout" sections of the
                          Slang specification
-/

namespace Slang.Layout

/-- Round `x` up to the next multiple of `a`.

The C++ helpers `align` (`slang-ir-layout.h:28`) and `_roundToAlignment`
(`slang-type-layout.cpp:19`) compute `(x + a - 1) & ~(a - 1)`, which is the
same number whenever `a` is a power of two. -/
def alignUp (x a : Nat) : Nat := (x + a - 1) / a * a

/-- A size and an alignment, both in bytes. -/
structure SizeAlign where
  size  : Nat
  align : Nat
deriving Repr, DecidableEq, Inhabited

/-- The distance between consecutive array elements of a type. -/
def SizeAlign.stride (l : SizeAlign) : Nat := alignUp l.size l.align

/-- The scalar types that can be stored in a buffer. -/
inductive Scalar where
  | bool
  | int8 | uint8
  | int16 | uint16 | half
  | int32 | uint32 | float
  | int64 | uint64 | double
deriving Repr, DecidableEq, Inhabited

/-- The types whose layout the models describe. -/
inductive Ty where
  | scalar (s : Scalar)
  | vector (s : Scalar) (n : Nat)
  | matrix (s : Scalar) (rows cols : Nat)
  | array  (elem : Ty) (n : Nat)
  | struct (fields : List Ty)
deriving Repr, Inhabited

/-- True for the types that the IR rules treat as composite when they decide
whether the next field must be re-aligned (`adjustOffset` tests for
`IRMatrixType`, `IRArrayTypeBase` and `IRStructType`). -/
def Ty.isComposite : Ty → Bool
  | .matrix .. | .array .. | .struct .. => true
  | _ => false

/-- Size of a scalar when `bool` occupies `boolSize` bytes. Every scalar is
naturally aligned: its alignment equals its size. -/
def scalarSize (boolSize : Nat) : Scalar → Nat
  | .bool => boolSize
  | .int8 | .uint8 => 1
  | .int16 | .uint16 | .half => 2
  | .int32 | .uint32 | .float => 4
  | .int64 | .uint64 | .double => 8

def scalarLayout (boolSize : Nat) (s : Scalar) : SizeAlign :=
  ⟨scalarSize boolSize s, scalarSize boolSize s⟩

/-- Double `a` until it is at least `size`, at most `fuel` times. With
`fuel = 64` and a power of two `a ≤ size`, the result is the smallest power of
two that is at least `size`. -/
def growToPow2 (size : Nat) : Nat → Nat → Nat
  | 0, a => a
  | fuel + 1, a => if a < size then growToPow2 size fuel (a * 2) else a

mutual
/-- Types the compiler accepts and that occupy storage: vectors and matrices
have one to four components per axis, arrays have at least one element, and
structs have at least one field. -/
def Ty.WF : Ty → Prop
  | .scalar _ => True
  | .vector _ n => 1 ≤ n ∧ n ≤ 4
  | .matrix _ rows cols => (1 ≤ rows ∧ rows ≤ 4) ∧ (1 ≤ cols ∧ cols ≤ 4)
  | .array e n => 1 ≤ n ∧ e.WF
  | .struct fs => fs ≠ [] ∧ Ty.WFList fs
def Ty.WFList : List Ty → Prop
  | [] => True
  | f :: fs => f.WF ∧ Ty.WFList fs
end

/-- The layout of a struct: where each field starts, and the size and
alignment of the whole. -/
structure StructLayout where
  offsets : List Nat
  total   : SizeAlign
deriving Repr, DecidableEq, Inhabited

end Slang.Layout

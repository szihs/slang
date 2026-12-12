/-
A transcription of the IR layout rules in `source/slang/ir/slang-ir-layout.cpp`.

Each `Rules` value mirrors one C++ subclass of `IRTypeLayoutRules`; each field
mirrors one virtual function. `layout` mirrors
`IRTypeLayoutRules::calcSizeAndAlignment`.

Left out: unsized arrays, explicit `[vk::offset]` fields, pointers, resources,
interfaces, tuples and enums.
-/
import Slang.Layout.Basic

namespace Slang.Layout.IR

structure Rules where
  /-- Size of `bool`: 4 by default, 1 under the C, CUDA and LLVM rules. -/
  boolSize : Nat
  /-- `getVectorSizeAndAlignment(element, count)` -/
  vector : SizeAlign → Nat → SizeAlign
  /-- `alignCompositeElement(layout)` -/
  alignComposite : SizeAlign → SizeAlign
  /-- `adjustOffset(offset, elementSize, lastFieldType, lastFieldAlignment)`.
  The third argument says whether the last field was a matrix, array or struct. -/
  adjustOffset : Nat → Nat → Bool → Nat → Nat

/-- `NaturalLayoutRules`, `slang-ir-layout.cpp:672`. -/
def natural : Rules where
  boolSize := 4
  vector e n := ⟨e.size * n, e.align⟩
  alignComposite l := l
  adjustOffset off _ _ _ := off

/-- `CLayoutRules`, `slang-ir-layout.cpp:700`. -/
def c : Rules where
  boolSize := 1
  vector e n := ⟨e.size * n, e.align⟩
  alignComposite l := ⟨alignUp l.size l.align, l.align⟩
  adjustOffset off _ _ lastAlign := alignUp off lastAlign

/-- `CUDALayoutRules`, `slang-ir-layout.cpp:749`. -/
def cuda : Rules :=
  { c with
    vector := fun e n =>
      let a := if n == 3 then e.align else e.align * n
      ⟨e.size * n, if a > 16 then 16 else a⟩ }

/-- `ConstantBufferLayoutRules`, `slang-ir-layout.cpp:781`. -/
def d3dConstantBuffer : Rules where
  boolSize := 4
  vector e n := ⟨e.size * n, e.align⟩
  alignComposite l := ⟨l.size, 16⟩
  adjustOffset off elemSize _ _ :=
    if off / 16 != (off + elemSize - 1) / 16 then alignUp off 16 else off

/-- `Std430LayoutRules`, `slang-ir-layout.cpp:819`. -/
def std430 : Rules where
  boolSize := 4
  vector e n := ⟨e.size * n, e.size * (if n == 3 then 4 else n)⟩
  alignComposite l := l
  adjustOffset off _ lastComposite lastAlign :=
    if lastComposite then alignUp off lastAlign else off

/-- `Std140LayoutRules`, `slang-ir-layout.cpp:856`. -/
def std140 : Rules :=
  { std430 with
    alignComposite := fun l =>
      let a := alignUp l.align 16
      ⟨alignUp l.size a, a⟩ }

/-- `LLVMLayoutRules`, `slang-ir-layout.cpp:895`. The vector alignment is the
loop `while (alignment < size) alignment *= 2`. -/
def llvm : Rules :=
  { c with
    vector := fun e n => ⟨e.size * n, growToPow2 (e.size * n) 64 e.align⟩ }

/-- `_calcArraySizeAndAlignment`, `slang-ir-layout.cpp:56`. -/
def arrayOf (r : Rules) (elem : SizeAlign) (count : Nat) : SizeAlign :=
  if count == 0 then ⟨0, 1⟩
  else
    let e := r.alignComposite elem
    ⟨e.stride * (count - 1) + e.size, e.align⟩

/-- The body of the struct loop at `slang-ir-layout.cpp:148-201`: given where
the previous field ended, return where the next field starts. -/
def place (r : Rules) (cur : Nat) (lastComposite : Bool) (lastAlign : Nat)
    (f : SizeAlign) : Nat :=
  alignUp (r.adjustOffset cur f.size lastComposite lastAlign) f.align

/-- Offsets of the fields of a struct. Each field is given as its layout and
whether its type is composite. -/
def fieldOffsets (r : Rules) :
    (cur : Nat) → (lastComposite : Bool) → (lastAlign : Nat) →
    List (SizeAlign × Bool) → List Nat
  | _, _, _, [] => []
  | cur, lc, la, (f, comp) :: fs =>
      let pos := place r cur lc la f
      pos :: fieldOffsets r (pos + f.size) comp f.align fs

/-- Where the last field of a struct ends. -/
def fieldsEnd (r : Rules) :
    (cur : Nat) → (lastComposite : Bool) → (lastAlign : Nat) →
    List (SizeAlign × Bool) → Nat
  | cur, _, _, [] => cur
  | cur, lc, la, (f, comp) :: fs =>
      fieldsEnd r (place r cur lc la f + f.size) comp f.align fs

/-- The alignment the struct loop accumulates: the largest field alignment,
starting from 1. -/
def fieldsAlign : List (SizeAlign × Bool) → Nat
  | [] => 1
  | (f, _) :: fs => max f.align (fieldsAlign fs)

/-- The struct case of `calcSizeAndAlignment`, including the offsets it
records on each field. -/
def structOf (r : Rules) (fields : List (SizeAlign × Bool)) : StructLayout :=
  { offsets := fieldOffsets r 0 false 0 fields
    total := r.alignComposite ⟨fieldsEnd r 0 false 0 fields, fieldsAlign fields⟩ }

mutual
/-- `IRTypeLayoutRules::calcSizeAndAlignment`, `slang-ir-layout.cpp:90`.
`colMajor` is the matrix layout mode. -/
def layout (r : Rules) (colMajor : Bool) : Ty → SizeAlign
  | .scalar s => scalarLayout r.boolSize s
  | .vector s n => r.vector (scalarLayout r.boolSize s) n
  | .matrix s rows cols =>
      if colMajor then arrayOf r (r.vector (scalarLayout r.boolSize s) rows) cols
      else arrayOf r (r.vector (scalarLayout r.boolSize s) cols) rows
  | .array e n => arrayOf r (layout r colMajor e) n
  | .struct fs => (structOf r (layoutFields r colMajor fs)).total
/-- The layouts of a list of fields, each paired with whether it is composite. -/
def layoutFields (r : Rules) (colMajor : Bool) : List Ty → List (SizeAlign × Bool)
  | [] => []
  | f :: fs => (layout r colMajor f, f.isComposite) :: layoutFields r colMajor fs
end

/-- The full layout of a struct type given by its field types. -/
def structLayout (r : Rules) (colMajor : Bool) (fields : List Ty) : StructLayout :=
  structOf r (layoutFields r colMajor fields)

/-- The stride the SPIR-V emitter writes as `ArrayStride` for an array whose
elements have layout `elem`. -/
def arrayStride (r : Rules) (elem : SizeAlign) : Nat :=
  (r.alignComposite elem).stride

end Slang.Layout.IR

/-
A transcription of the front-end layout rules in
`source/slang/layout-and-binding/slang-type-layout.cpp`.

Each `Rules` value mirrors one C++ subclass of `SimpleLayoutRulesImpl`; each
field mirrors one virtual function. These rules produce what the reflection
API reports.

Left out: unsized arrays, pointers, resources, and anything that is not
uniform data.
-/
import Slang.Layout.Basic

namespace Slang.Layout.FrontEnd

/-- `_roundUpToPowerOfTwo`, `slang-type-layout.cpp:45`: the smallest power of
two that is at least `value`. -/
def roundUpToPow2 (value : Nat) : Nat :=
  growToPow2 value 64 1

structure Rules where
  /-- Size of `bool` in `GetScalarLayout`. -/
  boolSize : Nat
  /-- `GetVectorLayout(elementType, elementInfo, elementCount)` -/
  vector : Scalar → SizeAlign → Nat → SizeAlign
  /-- `GetArrayLayout(elementInfo, elementCount)`: the array layout and the
  element stride. -/
  array : SizeAlign → Nat → SizeAlign × Nat
  /-- `BeginStructLayout()` -/
  beginStruct : SizeAlign
  /-- `AddStructField(structInfo, fieldInfo)` for a field of non-zero size:
  the field's offset and the updated struct. -/
  addField : SizeAlign → SizeAlign → Nat × SizeAlign
  /-- `EndStructLayout(structInfo)` -/
  endStruct : SizeAlign → SizeAlign

/-- `DefaultLayoutRulesImpl::GetArrayLayout`, `slang-type-layout.cpp:269`. -/
def defaultArray (elem : SizeAlign) (count : Nat) : SizeAlign × Nat :=
  let stride := alignUp elem.size elem.align
  (⟨if count == 0 then 0 else stride * (count - 1) + elem.size, elem.align⟩, stride)

/-- `DefaultLayoutRulesImpl::AddStructField`, `slang-type-layout.cpp:349`. -/
def defaultAddField (s f : SizeAlign) : Nat × SizeAlign :=
  let off := alignUp s.size f.align
  (off, ⟨off + f.size, max s.align f.align⟩)

/-- `DefaultLayoutRulesImpl`, `slang-type-layout.cpp:207`. Also what
`HLSLStructuredBufferLayoutRulesImpl` and `FXCShaderResourceLayoutRulesImpl`
compute. -/
def default : Rules where
  boolSize := 4
  vector _ e n := ⟨e.size * n, e.align⟩
  array := defaultArray
  beginStruct := ⟨0, 1⟩
  addField := defaultAddField
  endStruct s := s

/-- `GLSLBaseLayoutRulesImpl::GetArrayLayout`, `slang-type-layout.cpp:467`. -/
def glslArray (elem : SizeAlign) (count : Nat) : SizeAlign × Nat :=
  let (l, stride) := defaultArray elem count
  (⟨alignUp l.size l.align, l.align⟩, stride)

/-- `Std430LayoutRulesImpl`, `slang-type-layout.cpp:506`. -/
def std430 : Rules where
  boolSize := 4
  vector _ e n := ⟨e.size * n, roundUpToPow2 (e.size * n)⟩
  array := glslArray
  beginStruct := ⟨0, 1⟩
  addField := defaultAddField
  endStruct s := ⟨alignUp s.size s.align, s.align⟩

/-- `Std140LayoutRulesImpl`, `slang-type-layout.cpp:513`. -/
def std140 : Rules :=
  { std430 with
    array := fun e n => glslArray ⟨e.size, max e.align 16⟩ n
    beginStruct := ⟨0, 16⟩ }

/-- `HLSLConstantBufferLayoutRulesImpl`, `slang-type-layout.cpp:539`. -/
def hlslConstantBuffer : Rules where
  boolSize := 4
  vector _ e n := ⟨e.size * n, e.align⟩
  array e n := defaultArray ⟨e.size, max e.align 16⟩ n
  beginStruct := ⟨0, 16⟩
  addField s f :=
    let off := alignUp s.size f.align
    let off := if off / 16 != (off + f.size - 1) / 16 then alignUp off 16 else off
    (off, ⟨off + f.size, max s.align f.align⟩)
  endStruct s := s

/-- `CPULayoutRulesImpl`, `slang-type-layout.cpp:622`. -/
def cpu : Rules :=
  { default with
    boolSize := 1
    endStruct := fun s => ⟨alignUp s.size s.align, s.align⟩ }

/-- `LLVMLayoutRulesImpl`, `slang-type-layout.cpp:699`. -/
def llvm : Rules :=
  { cpu with
    vector := fun _ e n => ⟨e.size * n, roundUpToPow2 (e.size * n)⟩ }

/-- `CUDALayoutRulesImpl`, `slang-type-layout.cpp:768`. -/
def cuda : Rules :=
  { cpu with
    vector := fun s e n =>
      let size := e.size * n
      let align := if n == 3 then e.size else size
      let (size, align) :=
        if s == .half && n ≥ 3 then (alignUp size (e.size * 2), e.size * 2)
        else (size, align)
      ⟨size, min 16 align⟩ }

/-- `MetalLayoutRulesImpl`, `slang-type-layout.cpp:934`. -/
def metal : Rules :=
  { cpu with
    vector := fun _ e n =>
      let m := roundUpToPow2 n * e.size
      ⟨m, m⟩ }

/-- The struct loop in `StructTypeLayoutBuilder::addField`,
`slang-type-layout.cpp:4966`. A field of size zero is not passed to
`AddStructField`; it is reported at the current end of the struct. -/
def addFields (r : Rules) : SizeAlign → List SizeAlign → List Nat × SizeAlign
  | s, [] => ([], s)
  | s, f :: fs =>
      if f.size == 0 then
        let (offs, s') := addFields r s fs
        (s.size :: offs, s')
      else
        let (off, s1) := r.addField s f
        let (offs, s') := addFields r s1 fs
        (off :: offs, s')

def structOf (r : Rules) (fields : List SizeAlign) : StructLayout :=
  let (offs, s) := addFields r r.beginStruct fields
  { offsets := offs, total := r.endStruct s }

mutual
/-- `_createTypeLayout`, restricted to uniform data. `colMajor` is the matrix
layout mode; a column-major matrix swaps the two counts before calling
`GetMatrixLayout` (`slang-type-layout.cpp:5650`). -/
def layout (r : Rules) (colMajor : Bool) : Ty → SizeAlign
  | .scalar s => scalarLayout r.boolSize s
  | .vector s n => r.vector s (scalarLayout r.boolSize s) n
  | .matrix s rows cols =>
      let (major, minor) := if colMajor then (cols, rows) else (rows, cols)
      (r.array (r.vector s (scalarLayout r.boolSize s) minor) major).1
  | .array e n => (r.array (layout r colMajor e) n).1
  | .struct fs => (structOf r (layoutFields r colMajor fs)).total
def layoutFields (r : Rules) (colMajor : Bool) : List Ty → List SizeAlign
  | [] => []
  | f :: fs => layout r colMajor f :: layoutFields r colMajor fs
end

/-- The full layout of a struct type given by its field types. -/
def structLayout (r : Rules) (colMajor : Bool) (fields : List Ty) : StructLayout :=
  structOf r (layoutFields r colMajor fields)

/-- The element stride reported for an array whose elements have layout `elem`. -/
def arrayStride (r : Rules) (elem : SizeAlign) : Nat :=
  (r.array elem 1).2

end Slang.Layout.FrontEnd

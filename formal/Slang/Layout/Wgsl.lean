/-
A transcription of the memory layout rules of the WebGPU Shading Language,
W3C Candidate Recommendation Draft, https://www.w3.org/TR/WGSL/ (the copy read
on 2026-12-11), together with a model of the WGSL text that `slangc -target
wgsl` writes for buffer element types.

Rules transcribed, with their section names:

* § 14.4 "Memory Layout": `StrideOf(array<E, N>) = roundUp(AlignOf(E), SizeOf(E))`.
* § 14.4.1 "Alignment and Size": the table of `AlignOf` and `SizeOf` for
  `bool`, `i32`, `u32`, `f32`, `f16`, `atomic<T>`, `vecN<T>`, `matCxR<T>`,
  structures, `array<E, N>` and `array<E>`.
* § 14.4.2 "Structure Member Layout": `SizeOfMember`, `AlignOfMember` (taken
  from the `size` and `align` attributes when present) and
  `OffsetOfMember(S, i) = roundUp(AlignOfMember(S, i), OffsetOfMember(S, i-1) +
  SizeOfMember(S, i-1))`, with the first member at offset 0.
* § 14.4.5 "Address Space Layout Constraints": `RequiredAlignOf(S, C)` for both
  columns of its table (with and without the `uniform_buffer_standard_layout`
  language feature), the member-offset and array-stride constraints, the
  16-byte array stride in the uniform address space, and the
  `roundUp(16, SizeOf(S))` distance after a member of structure type.
* § 12.1 "align" and § 12.13 "size": the attribute constraints.
* § 6.5.2 "Host-shareable Types": `bool` is not a numeric scalar, so it is not
  host-shareable; a structure or array is host-shareable when its members or
  elements are.

`roundUp(k, n)` in the specification is `alignUp n k` here.

The model of the compiler's WGSL output (`emit`) transcribes
`lowerBufferElementTypeToStorageType` (`slang-ir-lower-buffer-element-type.cpp`)
as observed for `-target wgsl`, and `WGSLSourceEmitter::emitStructFieldAttributes`
(`slang-emit-wgsl.cpp:339-378`), which writes `@align(g)` on every member of a
lowered struct, `g` being the lowest set bit of `structAlignment | fieldOffset`,
that is `gcd(fieldOffset, structAlignment)` for a power-of-two struct alignment.
It never writes `@size`.
-/
import Slang.Layout.Basic
import Slang.Layout.IR
import Slang.Layout.FrontEnd

namespace Slang.Layout.Wgsl

/-! ## WGSL types -/

/-- The WGSL scalar types that can appear in a buffer. -/
inductive WScalar where
  | bool | i32 | u32 | f32 | f16
deriving Repr, DecidableEq, Inhabited

/-- A WGSL type as written in a declaration. A structure member carries its
type and its `@align` and `@size` attribute values, if any. `other` is any type
spelling the layout section does not define (for example `vec8<f16>`). -/
inductive WTy where
  | scalar (s : WScalar)
  | atomic (s : WScalar)
  | vec (s : WScalar) (n : Nat)
  | mat (s : WScalar) (cols rows : Nat)
  | array (elem : WTy) (n : Nat)
  | rtArray (elem : WTy)
  | struct (name : String) (members : List (WTy × Option Nat × Option Nat))
  | other (text : String)
deriving Repr, Inhabited

/-! ## § 14.4.1 Alignment and Size -/

/-- `bool`, `i32`, `u32`, `f32`: align 4, size 4. `f16`: align 2, size 2. -/
def scalarSA : WScalar → SizeAlign
  | .f16 => ⟨2, 2⟩
  | _ => ⟨4, 4⟩

/-- The `vecN<T>` rows of the table. Any other component count is not a WGSL
vector, so it has no layout. -/
def vecSA : WScalar → Nat → Option SizeAlign
  | .f16, 2 => some ⟨4, 4⟩
  | .f16, 3 => some ⟨6, 8⟩
  | .f16, 4 => some ⟨8, 8⟩
  | _, 2 => some ⟨8, 8⟩
  | _, 3 => some ⟨12, 16⟩
  | _, 4 => some ⟨16, 16⟩
  | _, _ => none

/-- `StrideOf` for an element layout: `roundUp(AlignOf(E), SizeOf(E))`. -/
def strideOf (e : SizeAlign) : Nat := alignUp e.size e.align

/-- `matCxR<T>`, general form: `AlignOf(vecR)`, `SizeOf(array<vecR, C>)`.
Matrices exist for `f32` and `f16` with 2 to 4 columns and rows. -/
def matSA (s : WScalar) (cols rows : Nat) : Option SizeAlign :=
  if (s == .f32 || s == .f16) && 2 ≤ cols && cols ≤ 4 then
    (vecSA s rows).map fun v => ⟨cols * strideOf v, v.align⟩
  else none

/-! ## § 14.4.2 Structure Member Layout -/

/-- `SizeOfMember` and `AlignOfMember`: the attribute value when present,
otherwise the size and alignment of the member's type. -/
def memberSA (t : SizeAlign) (alignAttr sizeAttr : Option Nat) : SizeAlign :=
  ⟨sizeAttr.getD t.size, alignAttr.getD t.align⟩

/-- `OffsetOfMember` for every member, starting from `e`, the end of the
previous member (0 for the first member: `roundUp(a, 0) = 0`, so the formula
for later members also gives `OffsetOfMember(S, 1) = 0`). -/
def memberOffsets : Nat → List SizeAlign → List Nat
  | _, [] => []
  | e, m :: ms =>
      let o := alignUp e m.align
      o :: memberOffsets (o + m.size) ms

/-- `justPastLastMember = OffsetOfMember(S, N) + SizeOfMember(S, N)`. -/
def justPast : Nat → List SizeAlign → Nat
  | e, [] => e
  | e, m :: ms => justPast (alignUp e m.align + m.size) ms

/-- `max(AlignOfMember(S, 1), ..., AlignOfMember(S, N))`. -/
def maxAlign : List SizeAlign → Nat
  | [] => 0
  | m :: ms => max m.align (maxAlign ms)

/-- The structure row of the table: `AlignOf(S)` is the largest member
alignment and `SizeOf(S) = roundUp(AlignOf(S), justPastLastMember)`. A
structure needs at least one member. -/
def structSA (ms : List SizeAlign) : Option SizeAlign :=
  if ms.isEmpty then none
  else
    let a := maxAlign ms
    some ⟨alignUp (justPast 0 ms) a, a⟩

mutual
/-- `AlignOf(T)` and `SizeOf(T)`, or `none` when the table does not define
them. A runtime-sized array is given one element (`NRuntime = 1`): only its
alignment and its offset matter when it ends a structure. -/
def layout : WTy → Option SizeAlign
  | .scalar s => some (scalarSA s)
  | .atomic s => if s == .i32 || s == .u32 then some ⟨4, 4⟩ else none
  | .vec s n => vecSA s n
  | .mat s c r => matSA s c r
  | .array e n => (layout e).map fun l => ⟨n * strideOf l, l.align⟩
  | .rtArray e => (layout e).map fun l => ⟨strideOf l, l.align⟩
  | .struct _ ms => (memberLayouts ms).bind structSA
  | .other _ => none
/-- `SizeOfMember` and `AlignOfMember` of every member. -/
def memberLayouts : List (WTy × Option Nat × Option Nat) → Option (List SizeAlign)
  | [] => some []
  | (t, a, s) :: ms =>
      match layout t, memberLayouts ms with
      | some l, some rest => some (memberSA l a s :: rest)
      | _, _ => none
end

/-- The offsets of the members of a structure. -/
def structOffsets (ms : List (WTy × Option Nat × Option Nat)) : Option (List Nat) :=
  (memberLayouts ms).map (memberOffsets 0)

/-! ## § 14.4.5 Address Space Layout Constraints, § 12.1, § 12.13, § 6.5.2 -/

/-- The address spaces a buffer can be in. -/
inductive Space where
  | uniform | storage
deriving Repr, DecidableEq

/-- `RequiredAlignOf(T, C)`. `standard` says whether the implementation
supports the `uniform_buffer_standard_layout` language feature; when it does,
or when `C` is not `uniform`, the first column of the table applies, which is
`AlignOf(T)` throughout. Otherwise arrays and structures in the uniform address
space need `roundUp(16, AlignOf(T))`. -/
def requiredAlign (standard : Bool) (sp : Space) (t : WTy) (l : SizeAlign) : Nat :=
  if standard || sp == .storage then l.align
  else match t with
    | .array .. | .rtArray .. | .struct .. => alignUp l.align 16
    | _ => l.align

/-- One violated rule: the section name and a description. -/
structure Violation where
  section_ : String
  what : String
deriving Repr

/-- Every rule of § 6.5.2, § 12.1, § 12.13 and § 14.4.5 that the store type
`t` of a variable in address space `sp` violates. `top` says whether `t` is the
store type itself (a runtime-sized array may only be the store type or the
last member of the store type). `lastOfTop` says whether `t` is the last member
of the store type. -/
partial def violations (standard : Bool) (sp : Space) : (top lastOfTop : Bool) → WTy → List Violation
  | _, _, .scalar .bool => [⟨"6.5.2 Host-shareable Types", "bool is not host-shareable"⟩]
  | _, _, .vec .bool _ => [⟨"6.5.2 Host-shareable Types", "vecN<bool> is not host-shareable"⟩]
  | _, _, .other s => [⟨"14.4.1 Alignment and Size", s!"`{s}` is not a type with a layout"⟩]
  | _, _, t@(.vec ..) | _, _, t@(.mat ..) | _, _, t@(.atomic ..) =>
      if (layout t).isNone then [⟨"14.4.1 Alignment and Size", "type has no layout"⟩] else []
  | _, _, .scalar _ => []
  | _, _, .array e n =>
      let here :=
        (if n == 0 then [⟨"6.5.2 Host-shareable Types", "array element count must be positive"⟩] else []) ++
        (match layout e with
         | none => []
         | some l =>
            let st := strideOf l
            let req := requiredAlign standard sp e l
            (if req == 0 || st % req != 0 then
              [⟨"14.4.5 Address Space Layout Constraints",
                s!"array stride {st} is not a multiple of RequiredAlignOf(element) = {req}"⟩] else []) ++
            (if !standard && sp == .uniform && st % 16 != 0 then
              [⟨"14.4.5 Address Space Layout Constraints",
                s!"uniform array stride {st} is not a multiple of 16"⟩] else []))
      here ++ violations standard sp false false e
  | top, last, .rtArray e =>
      (if sp == .uniform then
        [⟨"14.4.5 Address Space Layout Constraints", "runtime-sized array in the uniform address space"⟩]
       else if !(top || last) then
        [⟨"6.5.2 Host-shareable Types", "runtime-sized array is not the store type or its last member"⟩]
       else []) ++ violations standard sp false false e
  | top, _, .struct name ms =>
      let n := ms.length
      let inner := (ms.zipIdx.map fun ((t, _, _), i) =>
        violations standard sp false (top && i + 1 == n) t).flatten
      let attrs := (ms.map fun (t, a, s) =>
        match layout t with
        | none => []
        | some l =>
          (match s with
           | some k => if k < l.size then
               [⟨"12.13 size", s!"{name}: @size({k}) is smaller than SizeOf = {l.size}"⟩] else []
           | none => []) ++
          (match a with
           | some k =>
              if k == 0 then [⟨"12.1 align", s!"{name}: @align(0)"⟩]
              else if sp != .uniform && k % (requiredAlign standard sp t l) != 0 then
                [⟨"12.1 align",
                  s!"{name}: @align({k}) is not a multiple of RequiredAlignOf = {requiredAlign standard sp t l}"⟩]
              else []
           | none => [])).flatten
      let place :=
        match memberLayouts ms with
        | none => []
        | some sas =>
          let offs := memberOffsets 0 sas
          let rows := (ms.zip (offs.zip sas)).zipIdx
          (rows.map fun (((t, _, _), (o, _)), i) =>
            match layout t with
            | none => []
            | some l =>
              let req := requiredAlign standard sp t l
              (if req == 0 || o % req != 0 then
                [⟨"14.4.5 Address Space Layout Constraints",
                  s!"{name}: member {i} at offset {o} is not a multiple of RequiredAlignOf = {req}"⟩]
               else []) ++
              (match t, offs[i + 1]? with
               | .struct .., some next =>
                  if !standard && sp == .uniform && next - o < alignUp l.size 16 then
                    [⟨"14.4.5 Address Space Layout Constraints",
                      s!"{name}: member {i + 1} starts {next - o} bytes after structure member {i}, needs {alignUp l.size 16}"⟩]
                  else []
               | _, _ => [])).flatten
      (if ms.isEmpty then [⟨"14.4.1 Alignment and Size", s!"{name} has no members"⟩] else []) ++
        inner ++ attrs ++ place

/-! ## The compiler's WGSL output -/

/-- The WGSL scalar that `slangc` writes for a Slang scalar; the others have no
WGSL spelling (`slangc` reports an error or an internal error for them). -/
def wScalar : Scalar → Option WScalar
  | .bool => some .bool
  | .int32 => some .i32
  | .uint32 => some .u32
  | .float => some .f32
  | .half => some .f16
  | _ => none

/-- `get16ByteAlignedVectorElementCount` (`slang-ir-lower-buffer-element-type.cpp:426`):
the smallest component count `k ≥ n` whose vector size is a multiple of 16, for
the natural scalar size. -/
def count16 (s : WScalar) (n : Nat) : Nat :=
  let sz := (scalarSA s).size
  alignUp (sz * n) 16 / sz

/-- The vector type a Slang vector becomes; `other` when the component count is
not 2, 3 or 4 or the scalar has no WGSL spelling. A one-component vector is
emitted as its scalar. -/
def wVec (s : Scalar) (n : Nat) : WTy :=
  match wScalar s with
  | none => .other "unsupported scalar"
  | some w => if n == 1 then .scalar w else .vec w n

/-- True when lowering changes the element type of an array, so that the
array is wrapped in a struct (`_Array_<rule>_...`): the element is, or
contains, a struct or a matrix. Under std140 every array is wrapped. -/
def changes : Ty → Bool
  | .struct _ | .matrix .. => true
  | .array e _ => changes e
  | _ => false

/-- One wrapper struct with a single member `data`: what the lowering pass
writes for a matrix (`_MatrixStorage_...`) and for an array whose element type
changes (`_Array_...`). The emitter writes `@align(gcd(0, A)) = @align(A)`,
`A` being the IR alignment of the wrapped type. -/
def wrapper (name : String) (inner : WTy) (a : Nat) : WTy :=
  .struct name [(inner, some a, none)]

mutual
/-- The WGSL type that `slangc -target wgsl` writes for a buffer element of
Slang type `t`, when the buffer uses the IR layout rule `r`. `std140` turns on
the uniform-buffer lowering (`shouldTranslateArrayElementTo16ByteAlignedVectorForConstantBuffer`,
`slang-ir-lower-buffer-element-type.cpp:3428`): an array of scalars or vectors
becomes an array of vectors whose size is a multiple of 16, and so does each
column (or row) of a matrix. -/
def emit (r : IR.Rules) (std140 : Bool) (cm : Bool) : Ty → WTy
  | .scalar s => match wScalar s with
      | some w => .scalar w
      | none => .other "unsupported scalar"
  | .vector s n => wVec s n
  | .matrix s rows cols =>
      let (k, count) := if cm then (rows, cols) else (cols, rows)
      match wScalar s with
      | none => .other "unsupported scalar"
      | some w =>
          let k' := if std140 then count16 w k else k
          wrapper "_MatrixStorage" (.array (.vec w k') count)
            (IR.layout r cm (.matrix s rows cols)).align
  | .array e n =>
      let a := (IR.layout r cm (.array e n)).align
      match std140, e with
      | true, .scalar s =>
          match wScalar s with
          | some w => wrapper "_Array_std140" (.array (.vec w (count16 w 1)) n) a
          | none => .other "unsupported scalar"
      | true, .vector s k =>
          match wScalar s with
          | some w => wrapper "_Array_std140" (.array (.vec w (count16 w k)) n) a
          | none => .other "unsupported scalar"
      | _, _ =>
          if std140 || changes e then wrapper "_Array" (.array (emit r std140 cm e) n) a
          else .array (emit r std140 cm e) n
  | .struct fs =>
      let l := IR.structLayout r cm fs
      .struct "S" (emitFields r std140 cm l.total.align fs l.offsets)
/-- The members of an emitted struct: each field's type with `@align(gcd(offset, A))`. -/
def emitFields (r : IR.Rules) (std140 : Bool) (cm : Bool) (A : Nat) :
    List Ty → List Nat → List (WTy × Option Nat × Option Nat)
  | f :: fs, o :: os => (emit r std140 cm f, some (Nat.gcd o A), none) :: emitFields r std140 cm A fs os
  | _, _ => []
end

end Slang.Layout.Wgsl

/-
Memory layout of buffer contents for the CPU target, and the bytes ↔ value maps used by
structured and byte-address buffers.

Source: `CPULayoutRulesImpl` and `DefaultLayoutRulesImpl`
(source/slang/layout-and-binding/slang-type-layout.cpp:622-700 and the default rules above
it), at compiler `986e2f3d82`:

* a scalar has its natural size and alignment, except `bool`, which is one byte (:631-637);
  in a byte-address buffer a `bool` is a 4-byte `uint` instead (`bb = 4`):
  slang-ir-byte-address-legalize.cpp:1328-1347 loads it as `uint`, and :464-467 states that
  "each `bool` in a byte-address buffer occupies 4 bytes";
* a vector `vector<T,N>` is `N` elements of `T` packed, aligned like `T`;
* an array has stride = element size rounded up to the element alignment;
* a `struct` lays its fields out in order, each at the next multiple of its alignment, and the
  size is rounded up to the largest field alignment (C rules, :670-674);
* a matrix `Mat(T, R, C, layout)` is `R*C` elements of `T`, row by row for layout 1
  (row-major) and column by column for layout 2 (column-major, `-matrix-layout-column-major`);
  the layout operand values are `SlangMatrixLayoutMode` (include/slang.h:900-901).

Little-endian byte order (every host the CPU target runs on here).
-/
import Slang.IR.Syntax
import Slang.IR.Ops

namespace Slang.IR.Layout

open Slang.IR

def roundUp (x a : Nat) : Nat := if a == 0 then x else (x + a - 1) / a * a

/-- Offsets, total size and alignment of a C struct whose fields have the given
`(size, alignment)` pairs. -/
def structLayout (fs : List (Nat × Nat)) : List Nat × Nat × Nat :=
  let (offs, cur, al) := fs.foldl (fun (acc : List Nat × Nat × Nat) (f : Nat × Nat) =>
      let (offs, cur, al) := acc
      let o := roundUp cur f.2
      (offs ++ [o], o + f.1, max al f.2)) ([], 0, 1)
  (offs, roundUp cur al, al)

abbrev Structs := String → Option (List (String × Ty))

/-- `(size, alignment)` of a type under the CPU rules. -/
def tyLayout (structs : Structs) (bb : Nat := 1) : Nat → Ty → Option (Nat × Nat)
  | 0, _ => none
  | _+1, .int w _ => some (w / 8, w / 8)
  | _+1, .bool => some (bb, bb)
  | _+1, .float w => some (w / 8, w / 8)
  | n+1, .vec t k => do let (s, a) ← tyLayout structs bb n t; some (k * s, a)
  | n+1, .mat t r c _ => do let (s, a) ← tyLayout structs bb n t; some (r * c * s, a)
  | n+1, .arr t k => do let (s, a) ← tyLayout structs bb n t; some (k * roundUp s a, a)
  | n+1, .named nm => do
    let fs ← structs nm
    let ls ← fs.mapM (fun (f : String × Ty) => tyLayout structs bb n f.2)
    let (_, sz, al) := structLayout ls
    some (sz, al)
  | _, _ => none

/-- `(size, alignment)` of the type a value has; agrees with `tyLayout` on values of that
type (vectors, arrays and matrix rows are all `.arr`, and for scalar elements the stride is
the element size). -/
def valLayout (bb : Nat := 1) : Nat → Val → Option (Nat × Nat)
  | 0, _ => none
  | _+1, .int w _ _ => some (w / 8, w / 8)
  | _+1, .bool _ => some (bb, bb)
  | _+1, .f16 _ => some (2, 2)
  | _+1, .f32 _ => some (4, 4)
  | _+1, .f64 _ => some (8, 8)
  | _+1, .arr [] => some (0, 1)
  | n+1, .arr (x :: xs) => do
    let (s, a) ← valLayout bb n x
    some ((xs.length + 1) * roundUp s a, a)
  | n+1, .struct fs => do
    let ls ← fs.mapM (fun (f : String × Val) => valLayout bb n f.2)
    let (_, sz, al) := structLayout ls
    some (sz, al)
  | _, _ => none

def readLE (b : ByteArray) (off k : Nat) : Option Nat :=
  if off + k ≤ b.size then
    some ((List.range k).foldr (fun i acc => acc * 256 + (b.get! (off + i)).toNat) 0)
  else none

def writeLE (b : ByteArray) (off k v : Nat) : Option ByteArray :=
  if off + k ≤ b.size then
    some ((List.range k).foldl (fun b i => b.set! (off + i) ((v / 256 ^ i) % 256).toUInt8) b)
  else none

/-- Read a value of type `t` at byte `off`. -/
def decode (structs : Structs) (bb : Nat := 1) : Nat → Ty → ByteArray → Nat → Option Val
  | 0, _, _, _ => none
  | _+1, .int w s, b, off => (readLE b off (w / 8)).map fun v => .int w s (BitVec.ofNat w v)
  | _+1, .bool, b, off => (readLE b off bb).map fun v => .bool (v != 0)
  | _+1, .float 16, b, off => (readLE b off 2).map fun v => .f16 (BitVec.ofNat 16 v)
  | _+1, .float 32, b, off => (readLE b off 4).map fun v => .f32 (Float32.ofBits v.toUInt32)
  | _+1, .float 64, b, off => (readLE b off 8).map fun v => .f64 (Float.ofBits v.toUInt64)
  | n+1, .vec t k, b, off => do
    let (s, _) ← tyLayout structs bb n t
    let xs ← (List.range k).mapM fun i => decode structs bb n t b (off + i * s)
    some (.arr xs)
  | n+1, .mat t r c cm, b, off => do
    let (s, _) ← tyLayout structs bb n t
    let rows ← (List.range r).mapM fun i =>
      ((List.range c).mapM fun j =>
        decode structs bb n t b (off + (if cm then j * r + i else i * c + j) * s)).map Val.arr
    some (.arr rows)
  | n+1, .arr t k, b, off => do
    let (s, a) ← tyLayout structs bb n t
    let xs ← (List.range k).mapM fun i => decode structs bb n t b (off + i * roundUp s a)
    some (.arr xs)
  | n+1, .named nm, b, off => do
    let fs ← structs nm
    let ls ← fs.mapM (fun (f : String × Ty) => tyLayout structs bb n f.2)
    let (offs, _, _) := structLayout ls
    let vs ← (fs.zip offs).mapM fun (f, o) => decode structs bb n f.2 b (off + o)
    some (.struct ((fs.map (·.1)).zip vs))
  | _, _, _, _ => none

/-- Write value `v` at byte `off`, laid out by its own type (`valLayout`). -/
def encode (bb : Nat := 1) : Nat → Val → ByteArray → Nat → Option ByteArray
  | 0, _, _, _ => none
  | _+1, .int w _ x, b, off => writeLE b off (w / 8) x.toNat
  | _+1, .bool x, b, off => writeLE b off bb (if x then 1 else 0)
  | _+1, .f16 x, b, off => writeLE b off 2 x.toNat
  | _+1, .f32 x, b, off => writeLE b off 4 x.toBits.toNat
  | _+1, .f64 x, b, off => writeLE b off 8 x.toBits.toNat
  | _+1, .arr [], b, _ => some b
  | n+1, .arr (x :: xs), b, off => do
    let (s, a) ← valLayout bb n x
    let st := roundUp s a
    ((x :: xs).zipIdx).foldlM (fun b (v, i) => encode bb n v b (off + i * st)) b
  | n+1, .struct fs, b, off => do
    let ls ← fs.mapM (fun (f : String × Val) => valLayout bb n f.2)
    let (offs, _, _) := structLayout ls
    (fs.zip offs).foldlM (fun b ((_, v), o) => encode bb n v b (off + o)) b
  | _, _, _, _ => none

end Slang.IR.Layout

namespace Slang.IR.Layout

/-- Write value `v` of type `t` at byte `off`, laid out by `t` (so a column-major matrix is
written column by column). Falls back to the value's own layout where the type gives no
more information. -/
def encodeTy (structs : Structs) (bb : Nat := 1) : Nat → Ty → Val → ByteArray → Nat → Option ByteArray
  | 0, _, _, _, _ => none
  | n+1, .mat t r c true, .arr rows, b, off => do
    let (s, _) ← tyLayout structs bb n t
    (List.range r).foldlM (fun b i => (List.range c).foldlM (fun b j => do
      let row ← rows[i]?
      let x ← match row with | .arr xs => xs[j]? | _ => none
      encodeTy structs bb n t x b (off + (j * r + i) * s)) b) b
  | n+1, .arr t k, .arr xs, b, off => do
    let (s, a) ← tyLayout structs bb n t
    (xs.take k).zipIdx.foldlM (fun b (x, i) => encodeTy structs bb n t x b (off + i * roundUp s a)) b
  | n+1, .vec t k, .arr xs, b, off => do
    let (s, _) ← tyLayout structs bb n t
    (xs.take k).zipIdx.foldlM (fun b (x, i) => encodeTy structs bb n t x b (off + i * s)) b
  | n+1, .named nm, .struct vs, b, off => do
    let fs ← structs nm
    let ls ← fs.mapM (fun (f : String × Ty) => tyLayout structs bb n f.2)
    let (offs, _, _) := structLayout ls
    (fs.zip offs).foldlM (fun b ((k, t), o) => do
      let (_, v) ← vs.find? (·.1 == k)
      encodeTy structs bb n t v b (off + o)) b
  | n+1, _, v, b, off => encode bb n v b off

end Slang.IR.Layout

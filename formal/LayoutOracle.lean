/-
`layout-oracle`: prints test structs as Slang source together with the layout
each model expects for them, one JSON object per line.

    layout-oracle cases <count> <seed> <row|col> <plain|wide>

`tools/layout_diff.py` feeds each struct to `slangc` and compares what the
compiler reports with these expectations.
-/
import Slang.Layout.IR
import Slang.Layout.FrontEnd
import Slang.Layout.Spec
import Slang.Layout.Std430
import Slang.Layout.Std140
import Slang.Layout.D3DCB
import Slang.Layout.CCpu

open Slang.Layout

/-! ### Slang source for a type -/

def scalarName : Scalar → String
  | .bool => "bool"
  | .int8 => "int8_t" | .uint8 => "uint8_t"
  | .int16 => "int16_t" | .uint16 => "uint16_t" | .half => "half"
  | .int32 => "int" | .uint32 => "uint" | .float => "float"
  | .int64 => "int64_t" | .uint64 => "uint64_t" | .double => "double"

/-- One struct declaration: its name and the types of its fields. -/
structure Decl where
  name : String
  fields : List Ty
  source : String

structure NameState where
  next : Nat := 0
  decls : Array Decl := #[]

mutual
/-- The base type and array suffix to declare a variable of type `t`,
declaring any structs it contains on the way. -/
partial def tyExpr (t : Ty) : StateM NameState (String × String) := do
  match t with
  | .scalar s => pure (scalarName s, "")
  | .vector s n => pure (s!"vector<{scalarName s},{n}>", "")
  | .matrix s r c => pure (s!"matrix<{scalarName s},{r},{c}>", "")
  | .array e n =>
      let (base, suffix) ← tyExpr e
      pure (base, s!"[{n}]" ++ suffix)
  | .struct fs =>
      let name ← declare none fs
      pure (name, "")

partial def declare (name? : Option String) (fields : List Ty) : StateM NameState String := do
  let mut lines : Array String := #[]
  let mut i := 0
  for f in fields do
    let (base, suffix) ← tyExpr f
    lines := lines.push s!"    {base} f{i}{suffix};"
    i := i + 1
  let st ← get
  let name := name?.getD s!"T{st.next}"
  let source := s!"struct {name}\n\{\n" ++ "\n".intercalate lines.toList ++ "\n}\n"
  set { st with next := st.next + 1, decls := st.decls.push ⟨name, fields, source⟩ }
  pure name
end

/-- A path from a value of type `t` to one scalar inside it, as Slang source. -/
partial def leafPath : Ty → Option String
  | .scalar _ => some ""
  | .vector _ _ => some ".x"
  | .matrix .. => some "[0][0]"
  | .array e n => if n == 0 then none else (leafPath e).map ("[0]" ++ ·)
  | .struct fs => leafOfFields fs 0
where
  leafOfFields : List Ty → Nat → Option String
    | [], _ => none
    | f :: fs, i =>
        match leafPath f with
        | some p => some (s!".f{i}" ++ p)
        | none => leafOfFields fs (i + 1)

/-- Every array element type that occurs inside `t`. -/
partial def arrayElems : Ty → List Ty
  | .array e _ => e :: arrayElems e
  | .struct fs => fs.flatMap arrayElems
  | _ => []

/-- Absolute offsets of every field inside a value of type `t` that starts at
`base`, in the order DXC lists them: the fields of a nested struct first, then
the field that holds it. Arrays contribute their first element. -/
partial def flatOffsets (layout : List Ty → StructLayout) (base : Nat) : Ty → List Nat
  | .struct fs =>
      ((fs.zip (layout fs).offsets).map fun (f, off) =>
        flatOffsets layout (base + off) f ++ [base + off]).flatten
  | .array e _ => flatOffsets layout base e
  | _ => []

/-! ### A small deterministic random generator -/

abbrev Gen := StateM Nat

def nextNat (bound : Nat) : Gen Nat := do
  let s ← get
  let s' := (s * 6364136223846793005 + 1442695040888963407) % 18446744073709551616
  set s'
  pure ((s' / 4294967296) % bound)

def pick {α : Type} [Inhabited α] (xs : Array α) : Gen α := do
  let i ← nextNat xs.size
  pure xs[i]!

def plainScalars : Array Scalar :=
  #[.float, .float, .float, .int32, .uint32, .double, .double, .bool]

def wideScalars : Array Scalar :=
  #[.float, .float, .int32, .uint32, .double, .bool, .int8, .uint8, .int16, .uint16,
    .half, .int64, .uint64]

partial def genTy (wide : Bool) (depth : Nat) : Gen Ty := do
  let scalars := if wide then wideScalars else plainScalars
  let k ← nextNat (if depth == 0 then 6 else 10)
  if k < 3 then
    pure (.scalar (← pick scalars))
  else if k < 5 then
    pure (.vector (← pick scalars) (2 + (← nextNat 3)))
  else if k < 6 then
    let s ← pick (if wide then #[Scalar.float, .float, .double, .half] else #[Scalar.float, .float, .double])
    pure (.matrix s (2 + (← nextNat 3)) (2 + (← nextNat 3)))
  else if k < 8 then
    pure (.array (← genTy wide (depth - 1)) (1 + (← nextNat 3)))
  else
    pure (.struct (← genFields wide (depth - 1)))
where
  genFields (wide : Bool) (depth : Nat) : Gen (List Ty) := do
    let n ← nextNat 4
    let mut fs : List Ty := []
    for _ in [0:n + 1] do
      fs := (← genTy wide depth) :: fs
    pure fs

/-! ### JSON output -/

def jsonNats (xs : List Nat) : String :=
  "[" ++ ",".intercalate (xs.map toString) ++ "]"

def jsonStr (s : String) : String :=
  "\"" ++ (s.replace "\\" "\\\\" |>.replace "\"" "\\\"" |>.replace "\n" "\\n") ++ "\""

def jsonObj (kvs : List (String × String)) : String :=
  "{" ++ ",".intercalate (kvs.map fun (k, v) => jsonStr k ++ ":" ++ v) ++ "}"

/-- What one model expects for every struct of a case. -/
def expectation (decls : Array Decl) (top : Ty)
    (structLayout : List Ty → StructLayout) (layout : Ty → SizeAlign)
    (stride : SizeAlign → Nat) : String :=
  let structs := decls.toList.map fun d =>
    let l := structLayout d.fields
    (d.name, jsonObj [
      ("offsets", jsonNats l.offsets),
      ("fieldSizes", jsonNats (d.fields.map fun f => (layout f).size)),
      ("size", toString l.total.size),
      ("align", toString l.total.align)])
  let strides := (arrayElems top).map fun e => stride (layout e)
  jsonObj [("structs", jsonObj structs), ("strides", jsonNats strides),
           ("flat", jsonNats (flatOffsets structLayout 0 top))]

def feRules : List (String × FrontEnd.Rules) :=
  [("default", FrontEnd.default), ("std430", FrontEnd.std430), ("std140", FrontEnd.std140),
   ("hlslcb", FrontEnd.hlslConstantBuffer), ("cpu", FrontEnd.cpu), ("llvm", FrontEnd.llvm),
   ("cuda", FrontEnd.cuda), ("metal", FrontEnd.metal)]

def irRules : List (String × IR.Rules) :=
  [("natural", IR.natural), ("c", IR.c), ("cuda", IR.cuda), ("d3dcb", IR.d3dConstantBuffer),
   ("std430", IR.std430), ("std140", IR.std140), ("llvm", IR.llvm)]

def specRules : List (String × Spec.Rule × Spec.Reading) :=
  [("natural-prose", .natural, .prose), ("natural-algorithm", .natural, .algorithm),
   ("cstyle", .cStyle, .prose), ("d3dcb", .d3dConstantBuffer, .prose)]

def caseJson (id : Nat) (colMajor : Bool) (fields : List Ty) : String :=
  let top : Ty := .struct fields
  let (_, st) := (declare (some "S") fields).run {}
  let decls := st.decls
  let source := "\n".intercalate (decls.toList.map (·.source))
  let fe := feRules.map fun (n, r) =>
    (n, expectation decls top (FrontEnd.structLayout r colMajor) (FrontEnd.layout r colMajor)
          (FrontEnd.arrayStride r))
  let ir := irRules.map fun (n, r) =>
    (n, expectation decls top (IR.structLayout r colMajor) (IR.layout r colMajor)
          (IR.arrayStride r))
  let spec := specRules.map fun (n, rule, reading) =>
    (n, expectation decls top
          (Spec.structLayout Spec.elementAligned rule reading colMajor)
          (Spec.layout Spec.elementAligned rule reading colMajor)
          SizeAlign.stride)
  jsonObj [
    ("id", toString id),
    ("decls", jsonStr source),
    ("leaf", match leafPath top with | some p => jsonStr p | none => "null"),
    ("fe", jsonObj fe), ("ir", jsonObj ir), ("spec", jsonObj spec)]

/-- Structs worth testing on every run. -/
def fixedCases : List (List Ty) :=
  [ -- the struct on which the spec's two readings of natural layout differ
    [.scalar .double, .scalar .uint8, .scalar .uint8],
    -- a scalar after a three-component vector
    [.vector .float 3, .scalar .float],
    -- a scalar after an array of three-component vectors
    [.array (.vector .float 3) 2, .scalar .float],
    -- a scalar after a nested struct that ends in a three-component vector
    [.struct [.scalar .float, .vector .float 3], .scalar .float],
    -- a scalar after a matrix
    [.matrix .float 3 3, .scalar .float],
    [.matrix .float 2 3, .scalar .float, .matrix .float 3 2, .scalar .float],
    -- vectors that would straddle a 16-byte boundary
    [.scalar .float, .vector .float 4, .scalar .float, .vector .float 2, .vector .float 3],
    [.vector .float 2, .vector .float 3, .vector .float 2, .vector .float 2],
    -- doubles
    [.scalar .float, .vector .double 3, .scalar .float, .vector .double 2, .scalar .double],
    -- arrays of structs and structs of arrays
    [.scalar .float, .array (.struct [.vector .float 3, .scalar .float]) 2, .scalar .float],
    [.array (.struct [.scalar .float]) 3, .scalar .float],
    [.array (.array (.scalar .float) 3) 2, .scalar .float],
    [.struct [.struct [.scalar .float], .scalar .double], .scalar .float] ]

/-! ### Comparing the models with each other

`layout-oracle compare <randomCount> <seed>` runs every model on the same
structs and reports, for each pair of models that should agree, how many
structs they disagree on and the shortest one. It does not run `slangc`.
-/

/-- A compact rendering of a type, for reporting. -/
partial def showTy : Ty → String
  | .scalar s => scalarName s
  | .vector s n => s!"{scalarName s}{n}"
  | .matrix s r c => s!"{scalarName s}{r}x{c}"
  | .array e n => s!"{showTy e}[{n}]"
  | .struct fs => "{ " ++ "; ".intercalate (fs.map showTy) ++ " }"

/-- What a model says about a struct and everything nested in it: the field
offsets of every struct, and the stride of every array. -/
structure View where
  layout : Ty → SizeAlign
  structLayout : List Ty → StructLayout
  stride : SizeAlign → Nat

partial def observe (v : View) (withSize : Bool) : Ty → List Nat
  | .array e _ => v.stride (v.layout e) :: observe v withSize e
  | .struct fs =>
      let l := v.structLayout fs
      l.offsets ++ (if withSize then [l.total.size, l.total.align] else []) ++
        fs.flatMap (observe v withSize)
  | _ => []

def irView (r : IR.Rules) : View :=
  ⟨IR.layout r false, IR.structLayout r false, IR.arrayStride r⟩

def feView (r : FrontEnd.Rules) : View :=
  ⟨FrontEnd.layout r false, FrontEnd.structLayout r false, FrontEnd.arrayStride r⟩

def specViewOn (t : Spec.Target) (rule : Spec.Rule) (reading : Spec.Reading) : View :=
  ⟨Spec.layout t rule reading false, Spec.structLayout t rule reading false, SizeAlign.stride⟩

def specView (rule : Spec.Rule) (reading : Spec.Reading) : View :=
  specViewOn Spec.elementAligned rule reading

/-- The spec leaves the size of `bool` to the target. The C rules of both
implementations use one byte, so the C-style comparison uses that target. -/
def byteBool : Spec.Target := { Spec.elementAligned with boolSize := 1 }

/-- Pairs of models that are meant to describe the same layout. The flag says
whether struct sizes and alignments are compared as well as offsets. -/
def pairs : List (String × View × View × Bool) :=
  [ ("spec natural (prose)  vs  spec natural (algorithm)",
        specView .natural .prose, specView .natural .algorithm, true),
    ("spec natural (prose)  vs  IR natural", specView .natural .prose, irView IR.natural, true),
    ("spec natural (prose)  vs  front-end default",
        specView .natural .prose, feView FrontEnd.default, true),
    ("IR natural            vs  front-end default", irView IR.natural, feView FrontEnd.default, true),
    ("IR std430             vs  front-end std430", irView IR.std430, feView FrontEnd.std430, false),
    ("IR std140             vs  front-end std140", irView IR.std140, feView FrontEnd.std140, false),
    ("spec D3D cbuffer      vs  IR D3D cbuffer",
        specView .d3dConstantBuffer .prose, irView IR.d3dConstantBuffer, false),
    ("spec D3D cbuffer      vs  front-end HLSL cbuffer",
        specView .d3dConstantBuffer .prose, feView FrontEnd.hlslConstantBuffer, false),
    ("IR D3D cbuffer        vs  front-end HLSL cbuffer",
        irView IR.d3dConstantBuffer, feView FrontEnd.hlslConstantBuffer, false),
    ("spec C-style          vs  IR C", specViewOn byteBool .cStyle .prose, irView IR.c, true),
    ("spec C-style          vs  front-end CPU",
        specViewOn byteBool .cStyle .prose, feView FrontEnd.cpu, true),
    ("IR C                  vs  front-end CPU", irView IR.c, feView FrontEnd.cpu, true),
    ("IR CUDA               vs  front-end CUDA", irView IR.cuda, feView FrontEnd.cuda, true),
    ("IR LLVM               vs  front-end LLVM", irView IR.llvm, feView FrontEnd.llvm, true) ]

def allScalars : List Scalar :=
  [.bool, .int8, .uint8, .int16, .uint16, .half, .int32, .uint32, .float, .int64, .uint64, .double]

/-- Scalars, vectors and matrices. -/
def atoms : List Ty :=
  allScalars.map .scalar
  ++ (allScalars.flatMap fun s => [2, 3, 4].map fun n => Ty.vector s n)
  ++ ([Scalar.float, .double, .half].flatMap fun s =>
        [(2, 2), (2, 3), (3, 2), (3, 3), (3, 4), (4, 3), (4, 4)].map fun (r, c) => Ty.matrix s r c)

/-- Atoms, short arrays of atoms, and structs of at most two atoms. `zeroSized`
adds empty structs and zero-length arrays. -/
def pieces (zeroSized : Bool) : List Ty :=
  let small : List Ty := [.scalar .float, .scalar .double, .scalar .uint8, .scalar .uint16,
    .vector .float 2, .vector .float 3, .vector .float 4, .vector .double 3, .vector .half 3,
    .matrix .float 3 3, .matrix .float 2 3]
  atoms
  ++ (atoms.flatMap fun a => [1, 2, 3].map fun n => Ty.array a n)
  ++ (small.map fun a => Ty.struct [a])
  ++ (small.flatMap fun a => small.map fun b => Ty.struct [a, b])
  ++ (small.flatMap fun a => [Ty.array (.struct [a]) 2, Ty.array (.array a 2) 2])
  ++ (if zeroSized then
        [Ty.struct [], .array (.scalar .float) 0, .array (.vector .float 3) 0,
         .struct [.struct []], .array (.struct []) 2]
      else [])

structure Tally where
  disagreements : Nat := 0
  shortest : Option (List Ty) := none

def Tally.add (t : Tally) (fields : List Ty) : Tally :=
  let len := (showTy (.struct fields)).length
  let better := match t.shortest with
    | none => true
    | some old => len < (showTy (.struct old)).length
  { disagreements := t.disagreements + 1
    shortest := if better then some fields else t.shortest }

def runCompare (label : String) (cases : Array (List Ty)) : IO Unit := do
  IO.println s!"\n{label}: {cases.size} structs"
  for (name, a, b, withSize) in pairs do
    let mut t : Tally := {}
    for fields in cases do
      let ty := Ty.struct fields
      if observe a withSize ty != observe b withSize ty then
        t := t.add fields
    match t.shortest with
    | none => IO.println s!"  agree     {name}"
    | some fields =>
        let ty := Ty.struct fields
        IO.println s!"  DISAGREE  {name}: {t.disagreements} structs, shortest {showTy ty}"
        IO.println s!"              first  {observe a withSize ty}"
        IO.println s!"              second {observe b withSize ty}"

def compareMain (randomCount seed : Nat) : IO Unit := do
  -- every struct of one or two pieces
  let mk (zeroSized : Bool) : Array (List Ty) := Id.run do
    let ps := pieces zeroSized
    let mut cases : Array (List Ty) := #[]
    for a in ps do
      cases := cases.push [a]
      for b in ps do
        cases := cases.push [a, b]
    pure cases
  runCompare "structs of one or two fields, no zero-sized types" (mk false)
  runCompare "structs of one or two fields, with empty structs and zero-length arrays" (mk true)
  -- random deeper structs
  let mut g := seed
  let mut cases : Array (List Ty) := #[]
  for _ in [0:randomCount] do
    let (fields, g') := (genTy.genFields true 3).run g
    g := g'
    cases := cases.push fields
  runCompare "random structs up to three levels deep, no zero-sized types" cases

def main (args : List String) : IO UInt32 := do
  match args with
  | ["cases", count, seed, major, profile] =>
      let colMajor := major == "col"
      let wide := profile == "wide"
      let mut id := 0
      for fields in fixedCases do
        IO.println (caseJson id colMajor fields)
        id := id + 1
      let mut g := seed.toNat!
      for _ in [0:count.toNat!] do
        let (ty, g') := (genTy.genFields wide 2).run g
        g := g'
        IO.println (caseJson id colMajor ty)
        id := id + 1
      pure 0
  | ["compare", count, seed] =>
      compareMain count.toNat! seed.toNat!
      pure 0
  | _ =>
      IO.eprintln "usage: layout-oracle cases <count> <seed> <row|col> <plain|wide>"
      IO.eprintln "       layout-oracle compare <randomCount> <seed>"
      pure 1

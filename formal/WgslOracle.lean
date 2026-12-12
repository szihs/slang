/-
`wgsl-oracle`: the WGSL layout models as a command-line tool.

    wgsl-oracle cases <count> <seed> <row|col> <plain|wide>
        Prints test structs as Slang source, one JSON object per line, with
        the layouts the compiler models expect: the front-end rules that
        reflection follows (`fe`), the IR rules the emitter follows (`ir`) and
        the W3C layout of the WGSL text the emission model predicts (`emit`).

    wgsl-oracle w3c
        Reads one JSON object per line describing the structs and buffer
        variables parsed from a WGSL module, and prints for each line the W3C
        layout of every struct and every rule the module violates, under both
        readings of the uniform address space (`standard`: the
        `uniform_buffer_standard_layout` feature is supported; `classic`: it
        is not).

`tools/wgsl_diff.py` drives both.
-/

import Slang.Layout.Wgsl
import Slang.Layout.Khronos
import Lean.Data.Json

open Slang.Layout
open Slang.Layout.Wgsl
open Lean (Json)

/-! ### Slang source for a type (as in `LayoutOracle.lean`) -/

def scalarName : Scalar → String
  | .bool => "bool"
  | .int8 => "int8_t" | .uint8 => "uint8_t"
  | .int16 => "int16_t" | .uint16 => "uint16_t" | .half => "half"
  | .int32 => "int" | .uint32 => "uint" | .float => "float"
  | .int64 => "int64_t" | .uint64 => "uint64_t" | .double => "double"

structure Decl where
  name : String
  fields : List Ty
  source : String

structure NameState where
  next : Nat := 0
  decls : Array Decl := #[]

mutual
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

partial def leafPath : Ty → Option String
  | .scalar .bool => some ""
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

/-- `plain`: the 32-bit scalars WGSL has. `wide`: adds `half` and `bool`, and
matrices of `half` and `int`. -/
def scalarsFor (wide : Bool) : Array Scalar :=
  if wide then #[.float, .float, .int32, .uint32, .half, .half, .bool]
  else #[.float, .float, .float, .int32, .uint32]

def matScalarsFor (wide : Bool) : Array Scalar :=
  if wide then #[.float, .float, .half, .int32] else #[.float]

partial def genTy (wide : Bool) (depth : Nat) : Gen Ty := do
  let k ← nextNat (if depth == 0 then 6 else 10)
  if k < 3 then
    pure (.scalar (← pick (scalarsFor wide)))
  else if k < 5 then
    pure (.vector (← pick (scalarsFor wide)) (2 + (← nextNat 3)))
  else if k < 6 then
    pure (.matrix (← pick (matScalarsFor wide)) (2 + (← nextNat 3)) (2 + (← nextNat 3)))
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

def saJson (l : SizeAlign) : List (String × String) :=
  [("size", toString l.size), ("align", toString l.align)]

/-- What a Slang-side model says about every declared struct. -/
def modelJson (decls : Array Decl) (structLayout : List Ty → StructLayout)
    (layout : Ty → SizeAlign) : String :=
  jsonObj (decls.toList.map fun d =>
    let l := structLayout d.fields
    (d.name, jsonObj ([("offsets", jsonNats l.offsets),
      ("fieldSizes", jsonNats (d.fields.map fun f => (layout f).size))] ++ saJson l.total)))

/-- The W3C layout of the struct the emission model predicts for each decl. -/
def emitJson (decls : Array Decl) (r : IR.Rules) (std140 cm : Bool) : String :=
  jsonObj (decls.toList.map fun d =>
    let w := emit r std140 cm (.struct d.fields)
    let body := match w with
      | .struct _ ms =>
          match memberLayouts ms, structOffsets ms, layout w with
          | some sas, some offs, some tot =>
              jsonObj ([("offsets", jsonNats offs), ("fieldSizes", jsonNats (sas.map (·.size)))] ++
                saJson tot)
          | _, _, _ => "null"
      | _ => "null"
    (d.name, body))

def caseJson (id : Nat) (cm : Bool) (fields : List Ty) : String :=
  let top : Ty := .struct fields
  let (_, st) := (declare (some "S") fields).run {}
  let decls := st.decls
  let source := "\n".intercalate (decls.toList.map (·.source))
  let fe := [("std140", FrontEnd.std140), ("std430", FrontEnd.std430)].map fun (n, r) =>
    (n, modelJson decls (FrontEnd.structLayout r cm) (FrontEnd.layout r cm))
  let ir := [("std140", IR.std140), ("std430", IR.std430), ("d3dcb", IR.d3dConstantBuffer),
             ("natural", IR.natural)].map fun (n, r) =>
    (n, modelJson decls (IR.structLayout r cm) (IR.layout r cm))
  let em := [("std140", emitJson decls IR.std140 true cm),
             ("std430", emitJson decls IR.std430 false cm),
             ("d3dcb", emitJson decls IR.d3dConstantBuffer false cm)]
  jsonObj [
    ("id", toString id),
    ("decls", jsonStr source),
    ("leaf", match leafPath top with | some p => jsonStr p | none => "null"),
    ("fe", jsonObj fe), ("ir", jsonObj ir), ("emit", jsonObj em)]

/-- Structs worth testing on every run. -/
def fixedCases : List (List Ty) :=
  [ [.scalar .float, .vector .float 3, .array (.scalar .float) 2, .scalar .float],
    [.vector .float 3, .scalar .float],
    [.array (.vector .float 3) 2, .scalar .float],
    [.struct [.scalar .float, .vector .float 3], .scalar .float],
    [.struct [.scalar .float], .scalar .float],
    [.matrix .float 3 3, .scalar .float],
    [.matrix .float 2 3, .scalar .float, .matrix .float 3 2, .scalar .float],
    [.array (.scalar .float) 3, .scalar .float, .array (.vector .float 2) 2, .scalar .float],
    [.array (.array (.scalar .float) 3) 2, .scalar .float],
    [.array (.struct [.vector .float 3, .scalar .float]) 2, .scalar .float],
    [.scalar .half, .vector .half 3, .scalar .half, .array (.scalar .half) 2, .scalar .float],
    [.scalar .float, .scalar .bool, .vector .bool 3, .scalar .float],
    [.matrix .half 3 2, .scalar .half, .matrix .int32 2 3, .scalar .float] ]

/-! ### Reading parsed WGSL -/

/-- A WGSL type as `wgsl_diff.py` encodes it: `["f32"]`, `["vec", n, "f32"]`,
`["mat", c, r, "f32"]`, `["array", T, n]`, `["rtarray", T]`,
`["atomic", "u32"]`, `["struct", name]`, `["other", text]`. -/
def parseScalar : String → Option WScalar
  | "bool" => some .bool | "i32" => some .i32 | "u32" => some .u32
  | "f32" => some .f32 | "f16" => some .f16 | _ => none

def getNat (j : Json) : Nat := (j.getNat?).toOption.getD 0

def getStr (j : Json) : String := (j.getStr?).toOption.getD ""

partial def parseTy (structs : Json) (fuel : Nat) (j : Json) : WTy :=
  let arr := (j.getArr?).toOption.getD #[]
  let tag := getStr (arr[0]?.getD Json.null)
  let at_ (i : Nat) := arr[i]?.getD Json.null
  if fuel == 0 then .other "nesting too deep" else
  match tag with
  | "vec" => match parseScalar (getStr (at_ 2)) with
      | some s => .vec s (getNat (at_ 1))
      | none => .other s!"vec<{getStr (at_ 2)}>"
  | "mat" => match parseScalar (getStr (at_ 3)) with
      | some s => .mat s (getNat (at_ 1)) (getNat (at_ 2))
      | none => .other s!"mat<{getStr (at_ 3)}>"
  | "array" => .array (parseTy structs (fuel - 1) (at_ 1)) (getNat (at_ 2))
  | "rtarray" => .rtArray (parseTy structs (fuel - 1) (at_ 1))
  | "atomic" => match parseScalar (getStr (at_ 1)) with
      | some s => .atomic s
      | none => .other "atomic"
  | "struct" =>
      let name := getStr (at_ 1)
      match (structs.getObjVal? name).toOption with
      | none => .other s!"undeclared struct {name}"
      | some ms =>
          let members := ((ms.getArr?).toOption.getD #[]).toList.map fun m =>
            let ma := (m.getArr?).toOption.getD #[]
            let t := parseTy structs (fuel - 1) (ma[0]?.getD Json.null)
            let optNat (x : Json) : Option Nat := (x.getNat?).toOption
            (t, optNat (ma[1]?.getD Json.null), optNat (ma[2]?.getD Json.null))
          .struct name members
  | "other" => .other (getStr (at_ 1))
  | s => match parseScalar s with
      | some sc => .scalar sc
      | none => .other s

def violationsJson (vs : List Violation) : String :=
  "[" ++ ",".intercalate (vs.map fun v => jsonObj [("section", jsonStr v.section_), ("what", jsonStr v.what)]) ++ "]"

def w3cLine (line : String) : String :=
  match Json.parse line with
  | .error e => jsonObj [("error", jsonStr e)]
  | .ok j =>
      let structs := (j.getObjVal? "structs").toOption.getD (Json.mkObj [])
      let names : List String := match structs with
        | .obj kvs => kvs.toList.map (·.1)
        | _ => []
      let layouts := names.map fun n =>
        let t := parseTy structs 64 (Json.arr #[Json.str "struct", Json.str n])
        let body := match t with
          | .struct _ ms =>
              match memberLayouts ms, structOffsets ms, layout t with
              | some sas, some offs, some tot =>
                  jsonObj ([("offsets", jsonNats offs), ("fieldSizes", jsonNats (sas.map (·.size))),
                    ("strides", jsonNats (ms.map fun (mt, _, _) => match mt with
                      | .array e _ | .rtArray e => ((layout e).map strideOf).getD 0
                      | _ => 0))] ++ saJson tot)
              | _, _, _ => "null"
          | _ => "null"
        (n, body)
      let vars := ((j.getObjVal? "vars").toOption.bind (·.getArr?.toOption)).getD #[]
      let check (standard : Bool) : List Violation :=
        (vars.toList.map fun v =>
          let sp := if getStr ((v.getObjVal? "space").toOption.getD Json.null) == "uniform"
            then Space.uniform else Space.storage
          let t := parseTy structs 64 ((v.getObjVal? "type").toOption.getD Json.null)
          violations standard sp true false t).flatten
      jsonObj [("structs", jsonObj layouts),
               ("standard", violationsJson (check true)),
               ("classic", violationsJson (check false))]

partial def w3cLoop (stdin : IO.FS.Stream) (stdout : IO.FS.Stream) : IO Unit := do
  let line ← stdin.getLine
  if line.isEmpty then return
  let l := line.trimAsciiEnd.toString
  if !l.isEmpty then
    stdout.putStrLn (w3cLine l)
    stdout.flush
  w3cLoop stdin stdout

/-! ### Khronos text against the compiler models -/

partial def showTy : Ty → String
  | .scalar s => scalarName s
  | .vector s n => s!"{scalarName s}{n}"
  | .matrix s r c => s!"{scalarName s}{r}x{c}"
  | .array e n => s!"{showTy e}[{n}]"
  | .struct fs => "{ " ++ "; ".intercalate (fs.map showTy) ++ " }"

/-- Offsets of every struct and strides of every array inside `t`, as one
list: what an application can observe. -/
partial def observe (offsets : List Ty → List Nat) (stride : Ty → Nat) : Ty → List Nat
  | .array e _ => stride e :: observe offsets stride e
  | .struct fs => offsets fs ++ fs.flatMap (observe offsets stride)
  | _ => []

def allScalars : Array Scalar :=
  #[.float, .float, .int32, .uint32, .double, .bool, .half, .int16, .int64, .uint8]

partial def genAny (depth : Nat) : Gen Ty := do
  let k ← nextNat (if depth == 0 then 6 else 10)
  if k < 3 then pure (.scalar (← pick allScalars))
  else if k < 5 then pure (.vector (← pick allScalars) (2 + (← nextNat 3)))
  else if k < 6 then
    pure (.matrix (← pick #[Scalar.float, .double, .half]) (2 + (← nextNat 3)) (2 + (← nextNat 3)))
  else if k < 8 then pure (.array (← genAny (depth - 1)) (1 + (← nextNat 3)))
  else do
    let n ← nextNat 4
    let mut fs : List Ty := []
    for _ in [0:n + 1] do
      fs := (← genAny (depth - 1)) :: fs
    pure (.struct fs)

def khronosCompare (count seed : Nat) : IO Unit := do
  let mut g := seed
  let mut cases : Array Ty := #[]
  for _ in [0:count] do
    let (t, g') := (genAny 3).run g
    g := g'
    if let .struct _ := t then cases := cases.push t else cases := cases.push (.struct [t, .scalar .float])
  let khr (std : Khronos.Std) (rd : Khronos.Reading) (cm : Bool) : Ty → List Nat :=
    observe (Khronos.structOffsets std rd cm) (Khronos.arrayStride std rd cm)
  let ir (r : IR.Rules) (cm : Bool) : Ty → List Nat :=
    observe (fun fs => (IR.structLayout r cm fs).offsets) (fun e => IR.arrayStride r (IR.layout r cm e))
  let fe (r : FrontEnd.Rules) (cm : Bool) : Ty → List Nat :=
    observe (fun fs => (FrontEnd.structLayout r cm fs).offsets) (fun e => FrontEnd.arrayStride r (FrontEnd.layout r cm e))
  let pairs : List (String × (Bool → Ty → List Nat) × (Bool → Ty → List Nat)) :=
    [ ("Khronos std430 (matrix follows rule 4) vs IR std430", khr .std430 .matrixFollowsRule4, ir IR.std430),
      ("Khronos std430 (matrix follows rule 4) vs FE std430", khr .std430 .matrixFollowsRule4, fe FrontEnd.std430),
      ("Khronos std430 (matrix keeps vec4)     vs IR std430", khr .std430 .matrixKeepsVec4, ir IR.std430),
      ("Khronos std140                         vs IR std140", khr .std140 .matrixFollowsRule4, ir IR.std140),
      ("Khronos std140                         vs FE std140", khr .std140 .matrixFollowsRule4, fe FrontEnd.std140) ]
  IO.println s!"{cases.size} random structs (all twelve scalars, three levels), both matrix orders"
  for (name, a, b) in pairs do
    let mut bad := 0
    let mut shortest : Option Ty := none
    for t in cases do
      for cm in [false, true] do
        if a cm t != b cm t then
          bad := bad + 1
          if shortest.all (fun s => (showTy t).length < (showTy s).length) then shortest := some t
    match shortest with
    | none => IO.println s!"  agree     {name}"
    | some t => IO.println s!"  DISAGREE  {name}: {bad} of {2 * cases.size}; shortest {showTy t}: {a false t} vs {b false t} (row-major), {a true t} vs {b true t} (col-major)"

def main (args : List String) : IO UInt32 := do
  match args with
  | ["cases", count, seed, major, profile] =>
      let cm := major == "col"
      let wide := profile == "wide"
      let mut id := 0
      for fields in fixedCases do
        IO.println (caseJson id cm fields)
        id := id + 1
      let mut g := seed.toNat!
      for _ in [0:count.toNat!] do
        let (ty, g') := (genTy.genFields wide 2).run g
        g := g'
        IO.println (caseJson id cm ty)
        id := id + 1
      pure 0
  | ["khronos-compare", count, seed] =>
      khronosCompare count.toNat! seed.toNat!
      pure 0
  | ["w3c"] =>
      w3cLoop (← IO.getStdin) (← IO.getStdout)
      pure 0
  | _ =>
      IO.eprintln "usage: wgsl-oracle cases <count> <seed> <row|col> <plain|wide>"
      IO.eprintln "       wgsl-oracle w3c   (JSON lines on stdin)"
      pure 1

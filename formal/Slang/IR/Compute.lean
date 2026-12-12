/-
Running a compute entry point the way `render-test` runs a CPU `COMPARE_COMPUTE` test.

Sources (compiler and tools at `986e2f3d82`):
* Shader parameters. On the CPU target the IR collects the global shader parameters into one
  `global_param %globalParams : ConstantBuffer(%GlobalParams)` whose fields are the
  parameters (pass `collectGlobalUniformParameters`) and the entry point's uniform parameters
  into a first parameter `ConstantBuffer(%EntryPointParams)` (`collectEntryPointUniformParams`).
  render-test binds each `TEST_INPUT` entry to the parameter of that name
  (tools/render-test/shader-input-layout.cpp:955-985, render-test-main.cpp `assign*`).
* Buffer contents. `ubuffer(data=[...], stride=S, count=N)` is a buffer of
  `max(4 * len(data), N * S)` bytes holding the data words (render-test-main.cpp:490-545);
  `uniform`/`cbuffer` data are the bytes of the parameter's value (render-test-main.cpp:373-397).
  The driver script turns `TEST_INPUT` lines into a binding file (tools/ir_diff.py
  `bind_spec`); this module reads that file.
* Dispatch. `-compute-dispatch X,Y,Z` (default 1,1,1, render-test options.h:83) groups of
  `numThreads` threads. `SV_DispatchThreadID = groupID * numThreads + groupThreadID`,
  `SV_GroupIndex` is the flattened group-thread index (HLSL semantics). We run the groups and
  their threads one after another, x fastest; a test whose result depends on the order of
  threads (a data race) is outside what this model checks.
* Output. For each `out` entry, in order, render-test writes the buffer
  (ShaderInputLayout::writeBinding, shader-input-layout.cpp:1131-1275): without
  `-output-using-type`, every 32-bit word as `%X`; with it, a `type: <name>` line and then one
  line per element of the buffer's scalar type (`%f` for floats, decimal for integers), and
  `%X` words for `bool`, structs and byte-address buffers (scalar type None).
-/
import Slang.IR.Eval
import Slang.IR.Layout
import Slang.IR.Printf

namespace Slang.IR.Compute

open Slang.IR

structure Entry where
  kind : String
  name : String
  out : Bool := false
  stride : Nat := 0
  words : List Nat := []
  deriving Inhabited

structure Spec where
  dispatch : Nat × Nat × Nat := (1, 1, 1)
  typed : Bool := false
  entries : List Entry := []
  deriving Inhabited

def parseSpec (text : String) : Spec :=
  (text.splitOn "\n").foldl (fun sp line =>
    let ws := (line.splitOn " ").filter (· ≠ "")
    match ws with
    | ["dispatch", x, y, z] => { sp with dispatch := (x.toNat!, y.toNat!, z.toNat!) }
    | ["typed", t] => { sp with typed := t == "1" }
    | "buffer" :: n :: o :: stride :: rest =>
      { sp with entries := sp.entries ++ [{ kind := "buffer", name := n, out := o == "1",
                                            stride := stride.toNat!, words := rest.map String.toNat! }] }
    | "uniform" :: n :: o :: rest =>
      { sp with entries := sp.entries ++ [{ kind := "uniform", name := n, out := o == "1",
                                            words := rest.map String.toNat! }] }
    | "unsupported" :: n :: o :: rest =>
      { sp with entries := sp.entries ++ [{ kind := "unsupported " ++ " ".intercalate rest, name := n, out := o == "1" }] }
    | _ => sp) {}

def wordsBytes (ws : List Nat) : ByteArray :=
  ws.foldl (fun b w => (b.push (w % 256).toUInt8 |>.push (w / 256 % 256).toUInt8
    |>.push (w / 65536 % 256).toUInt8 |>.push (w / 16777216 % 256).toUInt8)) ByteArray.empty

def hintOf (m : Module) (n : String) : String := ((m.hints.find? (·.1 == n)).map (·.2)).getD n

/-- `v` (of type `t`) with the field at the name path `segs` replaced by `ws` decoded as that
field's type. Fields are found by their keys' name hints. -/
def setFieldPath (c : Ctx) : Nat → Ty → Val → List String → List Nat → Option Val
  | 0, _, _, _, _ => none
  | _+1, t, _, [], ws => Layout.decode c.structFields 1 16 t (wordsBytes ws) 0
  | n+1, .named nm, .struct fs, seg :: rest, ws => do
    let ftys ← c.structFields nm
    let (k, ft) ← ftys.find? (fun (f : String × Ty) => hintOf c.mod f.1 == seg)
    let fv ← fs.lookup k
    let nv ← setFieldPath c n ft fv rest ws
    some (.struct (fs.map fun (k', x) => if k' == k then (k', nv) else (k', x)))
  | _, _, _, _, _ => none

/-- Apply `set NAME.path = data` entries (render-test-main.cpp:373 assignData writes the words at
the field the path names) to the value `v` of the parameter named `hint`. -/
def applyFieldSets (c : Ctx) (sp : Spec) (hint : String) (t : Ty) (v : Val) : Res Val := do
  let pre := hint ++ "."
  let mut v := v
  for e in sp.entries do
    if e.name.startsWith pre then
      if e.kind != "uniform" then throw (.unsupported s!"TEST_INPUT {e.kind} for field {e.name}")
      let segs := (e.name.drop pre.length).toString.splitOn "."
      match setFieldPath c 16 t v segs e.words with
      | some v' => v := v'
      | none => throw (.unsupported s!"TEST_INPUT field path {e.name}")
  return v

/-- The value of one shader parameter named `hint` of type `t`. Buffers it creates are
recorded with the entry name, for the output. -/
def bindParam (c : Ctx) (sp : Spec) (hint : String) (t : Ty) (st : St) (made : List (String × Nat))
    (pos : Option Nat := none) : Res (Val × St × List (String × Nat)) := do
  -- An entry without a name binds by position (render-test-main.cpp:793-804).
  let byPos : Option Entry := pos.bind fun i => (sp.entries[i]?).filter (·.name == "-")
  let e? := (sp.entries.find? (·.name == hint)).orElse fun _ => byPos
  let hint := if (sp.entries.find? (·.name == hint)).isSome then hint else
    match pos with | some i => if byPos.isSome then s!"#{i}" else hint | none => hint
  -- A parameter bound to an input the model does not have (a texture, a sampler, an object)
  -- has no value; using it stops the run as unsupported.
  if let some e := e? then
    if e.kind.startsWith "unsupported" then return (.undef, st, made)
  match t, e? with
  | .buffer _ elem, some e =>
    if e.kind != "buffer" then throw (.unsupported s!"TEST_INPUT {e.kind} for buffer parameter {hint}")
    let id := st.bufs.size
    return (.buf id, { st with bufs := st.bufs.push (elem, wordsBytes e.words) }, made ++ [(hint, id)])
  | .buffer _ _, none => return (.undef, st, made)
  | .ptr inner, _ =>
    let v ← match e? with
      | some e =>
        if e.kind != "uniform" then throw (.unsupported s!"TEST_INPUT {e.kind} for constant buffer {hint}")
        match Layout.decode c.structFields 1 16 inner (wordsBytes e.words) 0 with
        | some v => pure v
        | none => throw (.unsupported s!"uniform data for {hint} does not decode as its type")
      | none => pure ((zeroOf c.structFields 16 inner).getD (undefOf c.structFields 16 inner))
    let v ← applyFieldSets c sp hint inner v
    let cell := st.store.size
    return (.ptr cell [], { st with store := st.store.push v }, made)
  | _, some e =>
    if e.kind != "uniform" then throw (.unsupported s!"TEST_INPUT {e.kind} for parameter {hint}")
    match Layout.decode c.structFields 1 16 t (wordsBytes e.words) 0 with
    | some v => return (v, st, made)
    | none => throw (.unsupported s!"uniform data for {hint} does not decode as its type")
  | _, none =>
    return (← applyFieldSets c sp hint t ((zeroOf c.structFields 16 t).getD .undef), st, made)

/-- A parameter group (`GlobalParams`, `EntryPointParams`): a cell holding a struct whose
fields are bound by the field keys' name hints. -/
def bindGroup (c : Ctx) (sp : Spec) (fields : List (String × Ty)) (st : St) (made : List (String × Nat))
    (positional := false) : Res (Val × St × List (String × Nat)) := do
  let mut st := st
  let mut made := made
  let mut vs : Array (String × Val) := #[]
  for ((k, t), i) in fields.zipIdx do
    let (v, st', made') ← bindParam c sp (hintOf c.mod k) t st made (if positional then some i else none)
    st := st'
    made := made'
    vs := vs.push (k, v)
  let cell := st.store.size
  return (.ptr cell [], { st with store := st.store.push (.struct vs.toList) }, made)

/-- `SV_*` values for one thread, as `(x, y, z)` or a scalar. -/
def svValue (sem : String) (gid tid nt : Nat × Nat × Nat) : Option (List Nat) :=
  let (gx, gy, gz) := gid
  let (tx, ty, tz) := tid
  let (nx, ny, _) := nt
  match sem.toUpper with
  | "SV_DISPATCHTHREADID" => some [gx * nx + tx, gy * ny + ty, gz * nt.2.2 + tz]
  | "SV_GROUPID" => some [gx, gy, gz]
  | "SV_GROUPTHREADID" => some [tx, ty, tz]
  | "SV_GROUPINDEX" => some [tz * nx * ny + ty * nx + tx]
  | _ => none

def shapeSv (t : Ty) (xs : List Nat) : Option Val :=
  match t with
  | .int w s => (xs.head?).map fun x => .int w s (BitVec.ofNat w x)
  | .vec (.int w s) k => some (.arr ((xs.take k).map fun x => .int w s (BitVec.ofNat w x)))
  | _ => none

/-- Scalar type of a buffer for `-output-using-type`, or `none` (hex words). -/
def outScalar : Ty → Option Ty
  | .int w s => some (.int w s)
  | .float w => some (.float w)
  | .bool => some .bool
  | .vec t _ => outScalar t
  | .mat t _ _ _ => outScalar t
  | _ => none

def scalarName : Ty → String
  | .int 8 true => "int8_t" | .int 8 false => "uint8_t"
  | .int 16 true => "int16_t" | .int 16 false => "uint16_t"
  | .int 32 true => "int32_t" | .int 32 false => "uint32_t"
  | .int 64 true => "int64_t" | .int 64 false => "uint64_t"
  | .float 16 => "half" | .float 32 => "float" | .float 64 => "double"
  | .bool => "bool"
  | _ => "none"

def hexUpper (n : Nat) : String :=
  let ds := Nat.toDigits 16 n
  String.ofList (ds.map Char.toUpper)

def fmtF (d : Float) : String := Printf.formatFloat { conv := 'f' } d

/-- Text render-test writes for one output buffer. -/
def formatBuffer (typed : Bool) (elem : Ty) (b : ByteArray) : String := Id.run do
  let sc := if typed then outScalar elem else none
  let hexWords (b : ByteArray) : String := Id.run do
    let mut out := ""
    for i in [0:b.size / 4] do
      out := out ++ hexUpper ((Layout.readLE b (4 * i) 4).getD 0) ++ "\n"
    return out
  match sc with
  | some .bool => return "type: bool\n" ++ hexWords b
  | none =>
    let n := b.size / 4
    let mut out := ""
    for i in [0:n] do
      out := out ++ hexUpper ((Layout.readLE b (4 * i) 4).getD 0) ++ "\n"
    return out
  | some t =>
    let sz := match t with | .int w _ => w / 8 | .float w => w / 8 | _ => 4
    let mut out := "type: " ++ scalarName t ++ "\n"
    for i in [0:b.size / sz] do
      let raw := (Layout.readLE b (sz * i) sz).getD 0
      let line := match t with
        | .int w true => toString (BitVec.ofNat w raw).toInt
        | .int _ false => toString raw
        | .float 32 => fmtF (Float32.ofBits raw.toUInt32).toFloat
        | .float 64 => fmtF (Float.ofBits raw.toUInt64)
        | .float 16 => fmtF (FloatBits.doubleOfHalf (BitVec.ofNat 16 raw))
        | _ => ""
      out := out ++ line ++ "\n"
    return out

/-- Run the compute entry point of `m` over the dispatch in `sp` and return the output text
and the final state. `fuel` bounds each thread. -/
def run (m : Module) (fuel : Nat) (sp : Spec) (undefReads : Option Bool := none)
    (uninitOnes := false) : Res (String × St) := do
  let some f := m.entry? | throw (.malformed "no entry point")
  let some b := f.blocks.head? | throw (.unsupported "entry point without a body")
  let c0 : Ctx := { mod := m, globals := {} }
  -- Global shader parameters.
  let mut st : St := {}
  let mut made : List (String × Nat) := []
  let mut genv : Env := {}
  for i in m.globals do
    if let (.other "global_param", some r) := (i.op, i.res) then
      match i.ty with
      | .ptr (.named s) =>
        match c0.structFields s with
        | some fs =>
          let (v, st', made') ← bindGroup c0 sp fs st made (positional := true)
          st := st'; made := made'; genv := genv.insert r v
        | none => throw (.malformed s!"parameter group %{s} has no fields")
      | t =>
        let (v, st', made') ← bindParam c0 sp (hintOf m r) t st made
        st := st'; made := made'; genv := genv.insert r v
  let c : Ctx := { mod := m, globals := evalGlobals m genv, undefReads, uninitOnes }
  -- Entry-point parameters that do not vary per thread.
  let sems := b.sems ++ List.replicate (b.params.length - b.sems.length) none
  let mut fixed : List (Option Val) := []
  for ((_, t), sem) in b.params.zip sems do
    match sem, t with
    | some _, _ => fixed := fixed ++ [none]
    | none, .ptr (.named s) =>
      match c.structFields s with
      | some fs =>
        let (v, st', made') ← bindGroup c sp fs st made
        st := st'; made := made'; fixed := fixed ++ [some v]
      | none => throw (.malformed s!"parameter group %{s} has no fields")
    | none, _ => throw (.unsupported "entry-point parameter without a system-value semantic")
  let keyOf (e : Entry) (i : Nat) : String := if e.name == "-" then s!"#{i}" else e.name
  for (e, i) in sp.entries.zipIdx do
    if e.out && e.kind.startsWith "unsupported" then throw (.unsupported s!"TEST_INPUT {e.kind} (output)")
    if e.out && e.kind == "uniform" then throw (.unsupported "uniform data as output")
    if e.out && !(made.any (·.1 == keyOf e i)) then
      throw (.unsupported s!"output TEST_INPUT {e.name} matches no buffer parameter")
  let nt := f.numThreads.getD (1, 1, 1)
  let (dx, dy, dz) := sp.dispatch
  let (nx, ny, nz) := nt
  for gz in [0:dz] do
    for gy in [0:dy] do
      for gx in [0:dx] do
        for tz in [0:nz] do
          for ty in [0:ny] do
            for tx in [0:nx] do
              let mut args : List Val := []
              for (((_, t), sem), fx) in (b.params.zip sems).zip fixed do
                match fx, sem with
                | some v, _ => args := args ++ [v]
                | none, some sm =>
                  let some xs := svValue sm (gx, gy, gz) (tx, ty, tz) nt
                    | throw (.unsupported s!"entry-point semantic {sm}")
                  match t with
                  | .ptr inner =>
                    let some v := shapeSv inner xs | throw (.unsupported s!"type of {sm} parameter")
                    let cell := st.store.size
                    st := { st with store := st.store.push v }
                    args := args ++ [.ptr cell []]
                  | _ =>
                    let some v := shapeSv t xs | throw (.unsupported s!"type of {sm} parameter")
                    args := args ++ [v]
                | none, none => throw (.malformed "entry parameter")
              -- On the CPU target every global variable, `groupshared` ones included, is a
              -- local of the per-thread function `_<entry>` (the emitted `KernelContext`,
              -- pass `introduceExplicitGlobalContext`), so each thread starts with fresh
              -- copies and runs their initializers.
              let (c', st') ← initGlobalVars fuel c st
              let (_, st') ← callFunc fuel c' f.name args st'
              st := st'
  let mut out := ""
  for (e, i) in sp.entries.zipIdx do
    if e.out then
      match made.find? (·.1 == keyOf e i) with
      | some (_, id) => match st.bufs[id]? with
        | some (elem, bytes) => out := out ++ formatBuffer sp.typed elem bytes
        | none => throw (.malformed "output buffer")
      | none => throw (.malformed "output buffer")
  return (out, st)

end Slang.IR.Compute

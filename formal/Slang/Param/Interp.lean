/-
Executable interpreter for generated parameter-passing programs, with every meaning the harness
classifies against.

The program is flat: every scalar (a `uint` variable, a vector component, a matrix element, an
array element, a struct field) is one memory slot. The Python generator (`tools/param_diff.py`)
lays out globals and locals and writes the program as an s-expression (see `Slang.Param.SExpr`).

A place is
* `var glob base size dyn`: `size` consecutive slots starting at
  `base + Σ stride * value(index)` in the global area or the current frame;
* `swz ps`: the listed single-slot places, in order (a swizzle without repeated components);
* `acc p k`: a property or `__subscript` accessor over the single slot `p`: the getter returns the
  slot plus `k` and the setter stores its argument minus `k`. An accessor has no address, so it is
  passed by get-before/set-after in every meaning.

A meaning (`Config`) fixes:
* `byRef`: `out`/`inout` arguments are bound to the argument's slots (reference) or copied in a
  private slot and written back on return (copy);
* `inByRef`: `in` arguments that are places are bound by reference too (a borrow);
* `rl`: arguments, binary operands and the two sides of an assignment are evaluated right to left;
* `wbRL`: write-back of copied parameters happens right to left;
* `post`: the place a copied parameter is written back to is evaluated again after the call
  (otherwise its address is fixed when the argument is evaluated).

All arithmetic is on `uint` (mod 2^32).
-/
import Std.Data.HashMap

namespace Slang.Param.Interp

inductive Mode | inn | out | inout
  deriving DecidableEq, Repr, Inhabited

mutual
inductive Place
  | var (glob : Bool) (base size : Nat) (dyn : List (Nat × X))
  | swz (ps : List Place)
  | acc (p : Place) (k : Int)
inductive X
  | lit (n : Int)
  | inp (k : Nat)
  | rd (p : Place)
  | add (a b : X)
  | sub (a b : X)
  | mul (a b : X)
  | md (a : X) (n : Nat)
  | call (f : Nat) (args : List Arg)
  | pinc (p : Place)
  | ppre (p : Place)
inductive Arg
  | e (x : X)
  | p (p : Place)
end

instance : Inhabited X := ⟨.lit 0⟩
instance : Inhabited Place := ⟨.swz []⟩
instance : Inhabited Arg := ⟨.e (.lit 0)⟩

inductive S
  | set (p : Place) (x : X)
  | adds (p : Place) (x : X)
  | exp (x : X)
  | emit (x : X)
  | ret (x : X)

structure Func where
  nlocals : Nat
  params : List (Mode × Nat)
  body : List S

structure Prog where
  nglobals : Nat
  inputs : Array Int
  funcs : Array Func

structure Config where
  byRef : Bool
  inByRef : Bool
  rl : Bool
  wbRL : Bool
  post : Bool

def Config.name (c : Config) : String :=
  if c.byRef then
    (if c.inByRef then "borrow" else "ref") ++ (if c.rl then "/rl" else "/lr")
  else
    "copy" ++ (if c.rl then "/rl" else "/lr") ++ (if c.wbRL then "/wbrl" else "/wblr") ++
      (if c.post then "/post" else "/pre")

def allConfigs : List Config :=
  ([false, true].flatMap fun rl => [false, true].flatMap fun wb => [false, true].map fun post =>
    { byRef := false, inByRef := false, rl := rl, wbRL := wb, post := post }) ++
  ([false, true].flatMap fun ib => [false, true].map fun rl =>
    { byRef := true, inByRef := ib, rl := rl, wbRL := false, post := false })

def norm (v : Int) : Int := v % 4294967296

structure Frame where
  base : Nat
  nlocals : Nat
  bind : Array (Option Nat)

structure M where
  mem : Std.HashMap Nat Int := {}
  next : Nat
  out : Array Int := #[]
  steps : Nat := 0

abbrev I := StateT M (Except String)

/-- A place after its indices are evaluated. -/
inductive RP
  | plain (as : List Nat)
  | acc (a : Nat) (k : Int)

/-- How a parameter is bound in the callee. -/
inductive Bound
  | vals (vs : List Int)
  | alias (as : List Nat)
  | copy (rp : RP) (src : Place) (vs : List Int)

instance : Inhabited Bound := ⟨.vals []⟩

def tick : I Unit := do
  let m ← get
  if m.steps > 200000 then throw "step limit"
  set { m with steps := m.steps + 1 }

def rdMem (a : Nat) : I Int := do
  return (← get).mem.getD a 0

def wrMem (a : Nat) (v : Int) : I Unit :=
  modify fun m => { m with mem := m.mem.insert a (norm v) }

def readRP : RP → I (List Int)
  | .plain as => as.mapM rdMem
  | .acc a k => do return [norm ((← rdMem a) + k)]

def writeRP : RP → List Int → I Unit
  | .plain as, vs => (as.zip vs).forM fun (a, v) => wrMem a v
  | .acc a k, vs => match vs with
    | v :: _ => wrMem a (v - k)
    | [] => throw "accessor write with no value"

def slotAddr (p : Prog) (fr : Frame) (glob : Bool) (s : Nat) : I Nat := do
  if glob then
    if s < p.nglobals then return s else throw s!"global slot {s} out of range"
  else
    if s < fr.nlocals then
      match fr.bind[s]? with
      | some (some a) => return a
      | _ => return fr.base + s
    else throw s!"local slot {s} out of range"

mutual
partial def resolve (p : Prog) (c : Config) (fr : Frame) : Place → I RP
  | .var glob base size dyn => do
    let mut off : Int := base
    for (stride, x) in dyn do
      let v ← eval p c fr x
      off := off + stride * v
    if off < 0 then throw "negative index"
    let o := off.toNat
    let as ← (List.range size).mapM fun j => slotAddr p fr glob (o + j)
    return .plain as
  | .swz ps => do
    let mut as : List Nat := []
    for q in ps do
      match ← resolve p c fr q with
      | .plain bs => as := as ++ bs
      | .acc .. => throw "accessor inside swizzle"
    return .plain as
  | .acc q k => do
    match ← resolve p c fr q with
    | .plain [a] => return .acc a k
    | _ => throw "accessor over a non-scalar"

partial def eval (p : Prog) (c : Config) (fr : Frame) : X → I Int
  | .lit n => return norm n
  | .inp k => match p.inputs[k]? with
    | some v => return norm v
    | none => throw s!"input {k} missing"
  | .rd q => do
    let rp ← resolve p c fr q
    match ← readRP rp with
    | [v] => return v
    | _ => throw "read of a non-scalar place"
  | .add a b => bin p c fr a b (· + ·)
  | .sub a b => bin p c fr a b (· - ·)
  | .mul a b => bin p c fr a b (· * ·)
  | .md a n => do
    let v ← eval p c fr a
    if n == 0 then throw "modulo by zero" else return v % n
  | .call f args => callF p c fr f args
  | .pinc q => do
    let rp ← resolve p c fr q
    let vs ← readRP rp
    let v := vs.headD 0
    writeRP rp [v + 1]
    return v
  | .ppre q => do
    let rp ← resolve p c fr q
    let vs ← readRP rp
    let v := norm (vs.headD 0 + 1)
    writeRP rp [v]
    return v

partial def bin (p : Prog) (c : Config) (fr : Frame) (a b : X) (op : Int → Int → Int) : I Int := do
  if c.rl then
    let vb ← eval p c fr b
    let va ← eval p c fr a
    return norm (op va vb)
  else
    let va ← eval p c fr a
    let vb ← eval p c fr b
    return norm (op va vb)

partial def bindArg (p : Prog) (c : Config) (fr : Frame) (m : Mode) (size : Nat) : Arg → I Bound
  | .e x => do
    if m != .inn then throw "an expression passed to out/inout"
    return .vals [← eval p c fr x]
  | .p q => do
    let rp ← resolve p c fr q
    match m with
    | .inn =>
      match rp, c.inByRef with
      | .plain as, true => return .alias as
      | _, _ => return .vals (← readRP rp)
    | .out | .inout =>
      match rp, c.byRef with
      | .plain as, true => return .alias as
      | _, _ =>
        let vs ← if m == .inout then readRP rp else pure (List.replicate size 0)
        return .copy rp q vs

partial def callF (p : Prog) (c : Config) (fr : Frame) (f : Nat) (args : List Arg) : I Int := do
  tick
  let some fn := p.funcs[f]? | throw s!"no function {f}"
  if fn.params.length != args.length then throw s!"arity of function {f}"
  let idx := List.range args.length
  let order := if c.rl then idx.reverse else idx
  let ps := fn.params.toArray
  let as := args.toArray
  let mut bounds : Array Bound := Array.replicate args.length (.vals [])
  for i in order do
    let (m, size) := ps[i]!
    let b ← bindArg p c fr m size as[i]!
    bounds := bounds.set! i b
  -- Build the callee frame.
  let m0 ← get
  let base := m0.next
  set { m0 with next := base + fn.nlocals + 1 }
  let mut bind : Array (Option Nat) := Array.replicate fn.nlocals none
  let mut slot := 0
  for i in idx do
    let (_, size) := ps[i]!
    match bounds[i]! with
    | .alias as =>
      for (j, a) in (List.range size).zip as do
        bind := bind.set! (slot + j) (some a)
    | .vals vs | .copy _ _ vs =>
      for (j, v) in (List.range size).zip vs do
        wrMem (base + slot + j) v
    slot := slot + size
  for j in [slot:fn.nlocals] do
    wrMem (base + j) 0
  let callee : Frame := { base := base, nlocals := fn.nlocals, bind := bind }
  let r ← execBody p c callee fn.body
  -- Write back the copied parameters.
  let wbOrder := if c.wbRL then idx.reverse else idx
  let offs := (idx.foldl (fun (acc : Array Nat × Nat) i => (acc.1.push acc.2, acc.2 + (ps[i]!).2))
    (#[], 0)).1
  for i in wbOrder do
    match bounds[i]! with
    | .copy rp src _ =>
      let size := (ps[i]!).2
      let vs ← (List.range size).mapM fun j => rdMem (base + offs[i]! + j)
      let dst ← if c.post then resolve p c fr src else pure rp
      writeRP dst vs
    | _ => pure ()
  return r

partial def execBody (p : Prog) (c : Config) (fr : Frame) : List S → I Int
  | [] => return 0
  | s :: rest => do
    tick
    match s with
    | .ret x => return (← eval p c fr x)
    | .set q x =>
      if c.rl then
        let v ← eval p c fr x
        let rp ← resolve p c fr q
        writeRP rp [v]
      else
        let rp ← resolve p c fr q
        let v ← eval p c fr x
        writeRP rp [v]
    | .adds q x =>
      if c.rl then
        let v ← eval p c fr x
        let rp ← resolve p c fr q
        let old ← readRP rp
        writeRP rp [old.headD 0 + v]
      else
        let rp ← resolve p c fr q
        let old ← readRP rp
        let v ← eval p c fr x
        writeRP rp [old.headD 0 + v]
    | .exp x => discard <| eval p c fr x
    | .emit x => do
      let v ← eval p c fr x
      modify fun m => { m with out := m.out.push v }
    execBody p c fr rest
end

/-- Run function 0 (`main`) under meaning `c`; the result is the list of emitted values. -/
def run (p : Prog) (c : Config) : Except String (List Int) := do
  let fr : Frame := { base := 0, nlocals := 0, bind := #[] }
  let m0 : M := { next := p.nglobals }
  let (_, m) ← (callF p c fr 0 []).run m0
  return m.out.toList

end Slang.Param.Interp

/-
Big-step evaluator for the Slang IR subset, with explicit fuel. Compiler at `986e2f3d82`.

Control flow follows docs/design/ir.md:109-131: a block's parameters play the role of phis;
a branch evaluates all its arguments first and then binds them to the target block's
parameters simultaneously (ir.md:126). Terminators are those of slang-ir-insts.lua:1556-1640:

* `return_val v` returns `v` from the function;
* `unconditionalBranch t args` and `loop t break continue args` both transfer to `t` with
  `args` (the break/continue operands of `loop` are structural annotations; `loop` "<target>"
  is the block control goes to, LUA :1568);
* `ifElse c t f merge` and `conditionalBranch c t f` go to `t` if `c` else `f`;
* `switch v break default (caseVal caseBlock)*` goes to the first case whose value equals `v`,
  else to `default`;
* `unreachable` and `missingReturn` are undefined behaviour when reached.

Memory: `var` allocates a fresh cell in a store that is never freed (a function's locals can
not be reached after it returns because the IR has no address-escape for them in this subset).
A pointer is a cell plus a path of field keys and indices (`get_field_addr`, `getElementPtr`).

Fuel: every recursive call (function call, block transfer, instruction) consumes one unit, so
each function below is structurally recursive on the fuel and total.
-/
import Std.Data.HashMap
import Slang.IR.Ops
import Slang.IR.Printf
import Slang.IR.Layout
import Slang.IR.Intrinsics

namespace Slang.IR

abbrev Env := Std.HashMap String Val

structure St where
  store : Array Val := #[]
  out : String := ""
  /-- Every place where execution relied on a choice for unspecified or implementation-defined
  behaviour, in order. -/
  notes : Array String := #[]
  /-- Buffer resources: element type (`void` for byte-address buffers) and contents. -/
  bufs : Array (Ty × ByteArray) := #[]
  deriving Inhabited

structure Ctx where
  mod : Module
  globals : Env
  /-- Value chosen for `LoadFromUninitializedMemory`: `false` = zero, `true` = all bits set
  (integers), `true` (bools), `-1.0` (floats). Running both exposes outputs that depend on
  the choice. -/
  uninitOnes : Bool := false
  /-- Reading a variable before it is written: `none` = undefined behaviour (the default; the
  spec, declarations.md:105-107, allows "arbitrary results or undefined behaviour"),
  `some false` = the value read is zero, `some true` = all bits set. Running with both
  choices shows whether an output depends on the value read. -/
  undefReads : Option Bool := none

def Ctx.structFields (c : Ctx) (n : String) : Option (List (String × Ty)) :=
  (c.mod.findStruct? n).map (·.fields)

/-- Replace every leaf of a zero value by the "ones" choice. -/
def onesLike : Nat → Val → Val
  | 0, v => v
  | _+1, .int w s _ => .int w s (BitVec.allOnes w)
  | _+1, .bool _ => .bool true
  | _+1, .f16 _ => .f16 0xBC00
  | _+1, .f32 _ => .f32 (-1.0)
  | _+1, .f64 _ => .f64 (-1.0)
  | n+1, .arr xs => .arr (xs.map (onesLike n))
  | n+1, .struct fs => .struct (fs.map fun (k, v) => (k, onesLike n v))
  | _, v => v

def St.note (st : St) (msg : String) : St := { st with notes := st.notes.push msg }

def hasUndef : Nat → Val → Bool
  | 0, _ => false
  | _+1, .undef => true
  | n+1, .arr xs => xs.any (hasUndef n)
  | n+1, .struct fs => fs.any (fun f => hasUndef n f.2)
  | _, _ => false

/-- Replace the `undef` parts of a value of type `t` by zero (or all-ones) of their type. -/
def fillUndef (structs : String → Option (List (String × Ty))) (ones : Bool) : Nat → Ty → Val → Val
  | 0, _, v => v
  | n+1, t, .undef => match zeroOf structs n t with
    | some z => if ones then onesLike n z else z
    | none => .undef
  | n+1, .vec t _, .arr xs => .arr (xs.map (fillUndef structs ones n t))
  | n+1, .arr t _, .arr xs => .arr (xs.map (fillUndef structs ones n t))
  | n+1, .mat t _ k _, .arr xs => .arr (xs.map (fillUndef structs ones n (.vec t k)))
  | n+1, .named s, .struct fs => match structs s with
    | some tys => .struct (fs.map fun (k, v) => match tys.find? (·.1 == k) with
      | some (_, t) => (k, fillUndef structs ones n t v)
      | none => (k, v))
    | none => .struct fs
  | _, _, v => v

def lookupName (c : Ctx) (env : Env) (n : String) : Res Val :=
  match env[n]? with
  | some v => .ok v
  | none => match c.globals[n]? with
    | some v => .ok v
    | none => .error (.unsupported s!"unbound %{n} (global not evaluated)")

def termHead : Term → String
  | .ref n => "%" ++ n
  | .app h _ => h
  | .num t _ => t
  | .str _ => "string"

def evalOperand (c : Ctx) (env : Env) : Operand → Res Val
  | .ref n => lookupName c env n
  | .lit v => .ok v
  | .ty _ => .error (.unsupported "operand type-as-value")
  | .other t => .error (.unsupported s!"operand {termHead t}")

def Val.asIndex? : Val → Option Int
  | .int _ s v => some (intValue s v)
  | _ => none

def Val.asBool? : Val → Option Bool
  | .bool b => some b
  | _ => none

def ptrPointee : Ty → Ty
  | .ptr t => t
  | t => t

/-- True when the walk along `path` reaches an `undef` that has no shape: a `var` of a type
the model cannot lay out (for example a generic type before specialization). -/
def hitsUndef : Val → List PathElem → Bool
  | .undef, _ :: _ => true
  | v, p :: ps => match v.get? p with
    | some w => hitsUndef w ps
    | none => false
  | _, [] => false

/-- Read the value at `cell`/`path`. -/
def loadPtr (st : St) (cell : Nat) (path : List PathElem) : Res Val :=
  match st.store[cell]? with
  | none => .error (.ub "load through a dangling pointer")
  | some v => match v.getPath? path with
    | some x => .ok x
    | none => if hitsUndef v path then .error (.unsupported "load from a variable of unknown layout")
      else .error (.ub "load out of bounds")

def storePtr (st : St) (cell : Nat) (path : List PathElem) (x : Val) : Res St :=
  match st.store[cell]? with
  | none => .error (.ub "store through a dangling pointer")
  | some v => match v.setPath? path x with
    | some v' => .ok { st with store := st.store.set! cell v' }
    | none => if hitsUndef v path then .error (.unsupported "store to a variable of unknown layout")
      else .error (.ub "store out of bounds")

/-! Buffers. A structured buffer of `T` holds elements of the CPU layout of `T` back to back
(`Layout.tyLayout`); its element count is its byte size divided by that size. Reading or
writing outside the buffer is undefined behaviour (spec basics-behavior.md:40). -/

def bufElem (c : Ctx) (st : St) (id idx : Nat) : Res (Ty × ByteArray × Nat) :=
  match st.bufs[id]? with
  | none => .error (.ub "access through an unbound buffer")
  | some (t, b) => match Layout.tyLayout c.structFields 1 16 t with
    | none => .error (.unsupported "layout of this buffer element type")
    | some (sz, _) =>
      if sz > 0 ∧ (idx + 1) * sz ≤ b.size then .ok (t, b, idx * sz)
      else .error (.ub s!"structured buffer index {idx} out of bounds ({b.size} bytes, element {sz})")

def loadBuf (c : Ctx) (st : St) (id idx : Nat) (path : List PathElem) : Res Val := do
  let (t, b, off) ← bufElem c st id idx
  match Layout.decode c.structFields 1 16 t b off with
  | none => throw (.unsupported "decode of this buffer element type")
  | some v => match v.getPath? path with
    | some x => pure x
    | none => throw (.malformed "path into a buffer element")

def storeBuf (c : Ctx) (st : St) (id idx : Nat) (path : List PathElem) (x : Val) : Res St := do
  let (t, b, off) ← bufElem c st id idx
  match Layout.decode c.structFields 1 16 t b off with
  | none => throw (.unsupported "decode of this buffer element type")
  | some v => match v.setPath? path x with
    | none => throw (.malformed "path into a buffer element")
    | some v' => match Layout.encodeTy c.structFields 1 16 t v' b off with
      | some b' => pure { st with bufs := st.bufs.set! id (t, b') }
      | none => throw (.unsupported "encode of this buffer element")

/-- `byteAddressBufferLoad`: a value of type `t` at byte `off`. -/
def loadBytes (c : Ctx) (st : St) (id : Nat) (off : Int) (t : Ty) : Res Val :=
  match st.bufs[id]? with
  | none => .error (.ub "access through an unbound buffer")
  | some (_, b) =>
    match Layout.tyLayout c.structFields 4 16 t with
    | none => .error (.unsupported "layout of a byte-address load type")
    | some (sz, _) =>
      if off < 0 ∨ off.toNat + sz > b.size then .error (.ub s!"byte-address load at {off} out of bounds ({b.size} bytes)")
      else match Layout.decode c.structFields 4 16 t b off.toNat with
        | some v => .ok v
        | none => .error (.unsupported "decode of a byte-address load type")

def storeBytes (st : St) (id : Nat) (off : Int) (x : Val) : Res St :=
  match st.bufs[id]? with
  | none => .error (.ub "access through an unbound buffer")
  | some (t, b) =>
    match Layout.valLayout 4 16 x with
    | none => .error (.unsupported "layout of a byte-address store value")
    | some (sz, _) =>
      if off < 0 ∨ off.toNat + sz > b.size then .error (.ub s!"byte-address store at {off} out of bounds ({b.size} bytes)")
      else match Layout.encode 4 16 x b off.toNat with
        | some b' => .ok { st with bufs := st.bufs.set! id (t, b') }
        | none => .error (.unsupported "encode of a byte-address store value")

/-- Instructions with no run-time effect in this model: debug information and
compile-time assertions (`StaticAssert` is checked by the compiler, slang-ir-insts.lua:1646). -/
def noEffectOps : List String :=
  ["StaticAssert", "DebugLine", "DebugScope", "DebugNoScope", "DebugValue", "DebugInlinedAt",
   "DebugInlinedVariable", "DebugBuildIdentifier", "DebugFunction", "DebugEntryPointDecoration"]

/-- An access-chain operand of `updateElement`: an integer is an index; a reference that is not
a value names a struct field key. -/
def pathElemOf (c : Ctx) (env : Env) (o : Operand) : Res PathElem :=
  match o with
  | .ref n => match lookupName c env n with
    | .ok (.int _ s v) => .ok (.index (intValue s v).toNat)
    | _ => .ok (.field n)
  | .lit (.int _ s v) => .ok (.index (intValue s v).toNat)
  | _ => .error (.malformed "updateElement access chain")

/-- Notes for unspecified integer behaviour (SPEC expressions-operators.md:66-77, 120-131). -/
def binNote? (op : BinOp) (a b : Val) : Option String :=
  match op, a, b with
  | .shl, .int w _ _, .int _ s' y | .shr, .int w _ _, .int _ s' y =>
    let k := intValue s' y
    if shiftUnspecified w k then some s!"{op.name}: shift amount {k} for width {w} (unspecified; masked)" else none
  | .div, .int w true x, .int _ _ y | .irem, .int w true x, .int _ _ y =>
    if x == BitVec.intMin w && y == -1 then some s!"{op.name}: signed MIN by -1 at width {w} (unspecified)" else none
  | _, _, _ => none

/-! `bitCast` between aggregates and scalars. The VM aliases the operand's storage
(slang-emit-vm.cpp:1077-1082, natural host layout); we concatenate the leaves' bits in order,
least significant first, without padding, which agrees with that when the layout has no
padding (IMPL; the spec, expressions-conversions.md:470, leaves bit patterns
implementation-defined). -/

def natBits (w n : Nat) : List Bool := (List.range w).map fun i => n.testBit i

def bitsNat (bs : List Bool) : Nat := bs.foldr (fun b acc => 2 * acc + (if b then 1 else 0)) 0

def leafBits : Nat → Val → Option (List Bool)
  | 0, _ => none
  | _+1, .int w _ v => some (natBits w v.toNat)
  | _+1, .f16 b => some (natBits 16 b.toNat)
  | _+1, .f32 x => some (natBits 32 x.toBits.toNat)
  | _+1, .f64 x => some (natBits 64 x.toBits.toNat)
  | n+1, .arr xs => (xs.mapM (leafBits n)).map List.flatten
  | n+1, .struct fs => (fs.mapM (fun (p : String × Val) => leafBits n p.2)).map List.flatten
  | _, _ => none

def fromBits (structs : String → Option (List (String × Ty))) : Nat → Ty → List Bool → Option (Val × List Bool)
  | 0, _, _ => none
  | _+1, .int w s, bs =>
    if bs.length ≥ w then some (.int w s (BitVec.ofNat w (bitsNat (bs.take w))), bs.drop w) else none
  | _+1, .float 16, bs =>
    if bs.length ≥ 16 then some (.f16 (BitVec.ofNat 16 (bitsNat (bs.take 16))), bs.drop 16) else none
  | _+1, .float 32, bs =>
    if bs.length ≥ 32 then some (.f32 (Float32.ofBits (bitsNat (bs.take 32)).toUInt32), bs.drop 32) else none
  | _+1, .float 64, bs =>
    if bs.length ≥ 64 then some (.f64 (Float.ofBits (bitsNat (bs.take 64)).toUInt64), bs.drop 64) else none
  | n+1, .vec t k, bs => fromBitsList structs n (List.replicate k t) bs |>.map fun (vs, r) => (.arr vs, r)
  | n+1, .arr t k, bs => fromBitsList structs n (List.replicate k t) bs |>.map fun (vs, r) => (.arr vs, r)
  | n+1, .named s, bs => do
    let fs ← structs s
    let (vs, r) ← fromBitsList structs n (fs.map (·.2)) bs
    return (.struct ((fs.map (·.1)).zip vs), r)
  | _, _, _ => none
where
  fromBitsList (structs : String → Option (List (String × Ty))) : Nat → List Ty → List Bool → Option (List Val × List Bool)
    | _, [], bs => some ([], bs)
    | 0, _, _ => none
    | n+1, t :: ts, bs => do
      let (v, r) ← fromBits structs n t bs
      let (vs, r) ← fromBitsList structs n ts r
      return (v :: vs, r)

def isAggregate : Val → Bool
  | .arr _ | .struct _ => true
  | _ => false

def isAggregateTy : Ty → Bool
  | .arr _ _ | .named _ | .vec _ _ | .mat _ _ _ _ => true
  | _ => false

def operandName : Operand → Option String
  | .ref n => some n
  | _ => none

/-- Execute one instruction other than `call`. Returns the result value (if any) and the
new state. -/
def stepInst (c : Ctx) (env : Env) (i : Inst) (st : St) : Res (Option Val × St) := do
  let ev := evalOperand c env
  match i.op, i.args with
  | .bin op, [a, b] =>
    let x ← ev a
    let y ← ev b
    let st := match binNote? op x y with | some n => st.note n | none => st
    return (some (← evalBin op x y), st)
  | .un op, [a] => return (some (← evalUn op (← ev a)), st)
  | .cast .bitCast, [a] =>
    let x ← ev a
    if isAggregate x || isAggregateTy i.ty then
      match leafBits 16 x with
      | none => throw (.unsupported "bitCast of a value with non-numeric leaves")
      | some bs => match fromBits c.structFields 16 i.ty bs with
        | some (v, []) => return (some v, st.note "bitCast of an aggregate: leaves packed without padding")
        | _ => throw (.malformed "bitCast between types of different sizes")
    else return (some (← evalCast .bitCast i.ty x), st)
  | .cast op, [a] =>
    let x ← ev a
    let st := if castUnspecified op i.ty x then st.note s!"{repr op}: value out of range (unspecified; saturated)" else st
    return (some (← evalCast op i.ty x), st)
  | .select, [cnd, a, b] =>
    match ← ev cnd with
    | .bool true => return (some (← ev a), st)
    | .bool false => return (some (← ev b), st)
    | .undef => throw (.ub "select on an uninitialized condition")
    | .arr cs =>
      -- A vector condition selects component-wise (HLSL `select`/`?:` on vectors).
      let av ← ev a
      let bv ← ev b
      let pick (k : Nat) (v : Val) : Res Val := match v with
        | .arr xs => match xs[k]? with
          | some x => pure x
          | none => throw (.malformed "select operands of different lengths")
        | x => pure x
      let rs ← cs.zipIdx.mapM fun (cv, k) => do
        match cv with
        | .bool true => pick k av
        | .bool false => pick k bv
        | _ => throw (.malformed "select condition component")
      return (some (.arr rs), st)
    | _ => throw (.malformed "select condition")
  | .makeStruct, args =>
    match i.ty with
    | .named s => match c.structFields s with
      | some fs =>
        if fs.length = args.length then
          let vs ← args.mapM ev
          return (some (.struct ((fs.map (·.1)).zip vs)), st)
        else throw (.malformed s!"makeStruct arity for %{s}")
      | none => throw (.malformed s!"makeStruct of unknown struct %{s}")
    | _ => throw (.unsupported "makeStruct of a non-struct type")
  | .makeVector, args => return (some (.arr (flattenVec (← args.mapM ev))), st)
  | .makeArray, args => return (some (.arr (← args.mapM ev)), st)
  | .makeTuple, args => return (some (.arr (← args.mapM ev)), st)
  | .makeArrayFromElement, [a] =>
    match i.ty with
    | .arr _ k => return (some (.arr (List.replicate k (← ev a))), st)
    | _ => throw (.malformed "makeArrayFromElement type")
  | .makeVectorFromScalar, [a] =>
    match i.ty with
    | .vec _ k => return (some (.arr (List.replicate k (← ev a))), st)
    | _ => throw (.malformed "makeVectorFromScalar type")
  | .makeMatrixFromScalar, [a] =>
    match i.ty with
    | .mat _ r k _ => return (some (.arr (List.replicate r (.arr (List.replicate k (← ev a))))), st)
    | _ => throw (.malformed "makeMatrixFromScalar type")
  | .makeMatrix, args =>
    match i.ty with
    | .mat _ r k _ =>
      let vs ← args.mapM ev
      let rows := if vs.length = r ∧ vs.all (fun v => match v with | .arr _ => true | _ => false)
        then vs else (chunk k vs).map .arr
      if rows.length = r then return (some (.arr rows), st)
      else throw (.malformed "makeMatrix shape")
    | _ => throw (.malformed "makeMatrix type")
  | .getField, [a, .ref k] =>
    match ← ev a with
    | .struct fs => match fs.find? (·.1 == k) with
      | some (_, v) => return (some v, st)
      | none => throw (.malformed s!"get_field: no field %{k}")
    | .undef => throw (.ub "get_field of an uninitialized value")
    | _ => throw (.malformed "get_field of a non-struct")
  | .getFieldAddr, [p, .ref k] =>
    match ← ev p with
    | .ptr cell path => return (some (.ptr cell (path ++ [.field k])), st)
    | .bptr b j path => return (some (.bptr b j (path ++ [.field k])), st)
    | _ => throw (.unsupported "get_field_addr of a non-local pointer")
  | .getElement, [a, idx] =>
    let v ← ev a
    let j ← ev idx
    match v, j.asIndex? with
    | .arr xs, some n =>
      if h : 0 ≤ n ∧ n.toNat < xs.length then return (some xs[n.toNat], st)
      else throw (.ub s!"getElement index {n} out of bounds {xs.length}")
    | .undef, _ => throw (.ub "getElement of an uninitialized value")
    | _, _ => throw (.malformed "getElement operands")
  | .getElementPtr, [p, idx] =>
    match ← ev p, (← ev idx).asIndex? with
    | .ptr cell path, some n =>
      if 0 ≤ n then return (some (.ptr cell (path ++ [.index n.toNat])), st)
      else throw (.ub s!"getElementPtr negative index {n}")
    | .bptr b j path, some n =>
      if 0 ≤ n then return (some (.bptr b j (path ++ [.index n.toNat])), st)
      else throw (.ub s!"getElementPtr negative index {n}")
    | _, _ => throw (.unsupported "getElementPtr of a non-local pointer")
  | .getOffsetPtr, [p, off] =>
    match ← ev p, (← ev off).asIndex? with
    | .ptr cell path, some k =>
      match path.getLast? with
      | some (.index j) =>
        let j' : Int := j + k
        if 0 ≤ j' then return (some (.ptr cell (path.dropLast ++ [.index j'.toNat])), st)
        else throw (.ub "getOffsetPtr before the start of an array")
      | _ => if k == 0 then return (some (.ptr cell path), st)
             else throw (.unsupported "getOffsetPtr on a pointer that is not into an array")
    | _, _ => throw (.unsupported "getOffsetPtr operands")
  | .swizzle, a :: idxs =>
    let v ← ev a
    let is ← idxs.mapM fun o => do
      match (← ev o).asIndex? with
      | some n => pure n.toNat
      | none => throw (.malformed "swizzle index")
    match v with
    | .arr xs =>
      let picked ← is.mapM fun n => match xs[n]? with
        | some x => pure x
        | none => throw (.malformed "swizzle index out of range")
      match i.ty, picked with
      | .vec _ _, _ => return (some (.arr picked), st)
      | _, [x] => return (some x, st)
      | _, _ => throw (.malformed "swizzle result type")
    | .undef => throw (.ub "swizzle of an uninitialized value")
    | _ => throw (.malformed "swizzle of a non-vector")
  | .var, [] =>
    let cell := st.store.size
    let v := undefOf c.structFields 16 (ptrPointee i.ty)
    return (some (.ptr cell []), { st with store := st.store.push v })
  | .load, [p] =>
    match ← ev p with
    | .ptr cell path =>
      let v ← loadPtr st cell path
      match c.undefReads with
      | some ones =>
        if hasUndef 32 v then
          return (some (fillUndef c.structFields ones 32 i.ty v),
            st.note s!"read of an uninitialized variable: chose {if ones then "all-ones" else "zero"}")
        else return (some v, st)
      | none => return (some v, st)
    | .bptr b j path => return (some (← loadBuf c st b j path), st)
    | _ => throw (.unsupported "load from a non-local pointer")
  | .store, [p, x] =>
    match ← ev p with
    | .ptr cell path => return (none, ← storePtr st cell path (← ev x))
    | .bptr b j path => return (none, ← storeBuf c st b j path (← ev x))
    | _ => throw (.unsupported "store to a non-local pointer")
  | .printf, fmt :: rest =>
    match ← ev fmt with
    | .str f =>
      let args ← match rest with
        | [] => pure []
        | [t] => match ← ev t with
          | .struct fs => pure (fs.map (·.2))
          | .arr vs => pure vs
          | _ => throw (.malformed "Printf arguments are not a tuple")
        | _ => throw (.malformed "Printf operand count")
      if args.any (fun v => match v with | .undef => true | _ => false) then
        throw (.ub "printf of an uninitialized value")
      match Printf.format f.toList args "" [] with
      | .ok (s, notes) =>
        let st := notes.foldl St.note st
        return (none, { st with out := st.out ++ s })
      | .error e => throw (.unsupported e)
    | _ => throw (.unsupported "Printf with a non-literal format")
  | .loadFromUninitializedMemory, [] =>
    match zeroOf c.structFields 16 i.ty with
    | some z =>
      if c.uninitOnes then return (some (onesLike 16 z), st.note "LoadFromUninitializedMemory: chose all-ones")
      else return (some z, st.note "LoadFromUninitializedMemory: chose the zero value")
    | none => throw (.unsupported "LoadFromUninitializedMemory of this type")
  | .defaultConstruct, [] =>
    match zeroOf c.structFields 16 i.ty with
    | some z => return (some z, st)
    | none => throw (.unsupported "defaultConstruct of this type")
  | .other "rwstructuredBufferGetElementPtr", [b, idx] =>
    match ← ev b, (← ev idx).asIndex? with
    | .buf id, some n =>
      if 0 ≤ n then return (some (.bptr id n.toNat []), st)
      else throw (.ub s!"structured buffer index {n}")
    | .undef, _ => throw (.unsupported "buffer parameter with no modelled TEST_INPUT binding")
    | _, _ => throw (.malformed "rwstructuredBufferGetElementPtr operands")
  | .other "structuredBufferLoad", b :: idx :: _ | .other "rwstructuredBufferLoad", b :: idx :: _ =>
    match ← ev b, (← ev idx).asIndex? with
    | .buf id, some n =>
      if 0 ≤ n then return (some (← loadBuf c st id n.toNat []), st)
      else throw (.ub s!"structured buffer index {n}")
    | .undef, _ => throw (.unsupported "buffer parameter with no modelled TEST_INPUT binding")
    | _, _ => throw (.malformed "structuredBufferLoad operands")
  | .other "rwstructuredBufferStore", [b, idx, x] =>
    match ← ev b, (← ev idx).asIndex? with
    | .buf id, some n =>
      if 0 ≤ n then return (none, ← storeBuf c st id n.toNat [] (← ev x))
      else throw (.ub s!"structured buffer index {n}")
    | _, _ => throw (.malformed "rwstructuredBufferStore operands")
  | .other "StructuredBufferGetDimensions", [b] =>
    match ← ev b with
    | .buf id => match st.bufs[id]? with
      | some (t, bytes) => match Layout.tyLayout c.structFields 1 16 t with
        | some (sz, _) =>
          let n := if sz = 0 then 0 else bytes.size / sz
          return (some (.arr [.int 32 false (BitVec.ofNat 32 n), .int 32 false (BitVec.ofNat 32 sz)]), st)
        | none => throw (.unsupported "layout of this buffer element type")
      | none => throw (.ub "GetDimensions of an unbound buffer")
    | _ => throw (.malformed "StructuredBufferGetDimensions operand")
  | .other "byteAddressBufferLoad", b :: off :: _ =>
    match ← ev b, (← ev off).asIndex? with
    | .buf id, some o => return (some (← loadBytes c st id o i.ty), st)
    | .undef, _ => throw (.unsupported "buffer parameter with no modelled TEST_INPUT binding")
    | _, _ => throw (.malformed "byteAddressBufferLoad operands")
  | .other "byteAddressBufferStore", [b, off, _, x] =>
    match ← ev b, (← ev off).asIndex? with
    | .buf id, some o => return (none, ← storeBytes st id o (← ev x))
    | _, _ => throw (.malformed "byteAddressBufferStore operands")
  | .other "makeUInt64", [lo, hi] =>
    match ← ev lo, ← ev hi with
    | .int _ _ l, .int _ _ h => return (some (.int 64 false (BitVec.ofNat 64 (h.toNat * 2 ^ 32 + l.toNat))), st)
    | _, _ => throw (.malformed "makeUInt64 operands")
  | .other "updateElement", old :: new :: chain =>
    let v ← ev old
    let x ← ev new
    let path ← chain.mapM (pathElemOf c env)
    match v.setPath? path x with
    | some v' => return (some v', st)
    | none => throw (.malformed "updateElement path")
  | .other "swizzledStore", p :: src :: idxs =>
    let pv ← ev p
    let sv ← ev src
    let is ← idxs.mapM fun o => do
      match (← ev o).asIndex? with
      | some n => pure n.toNat
      | none => throw (.malformed "swizzledStore index")
    let comps := match sv with | .arr xs => xs | x => [x]
    let mut st := st
    -- Component `i` of the source goes to destination component `idxs[i]`
    -- (CLikeSourceEmitter::_emitSwizzleStorePerElement, slang-emit-c-like.cpp:498-531).
    for (k, j) in is.zipIdx do
      let x ← match comps[j]? with
        | some x => pure x
        | none => throw (.malformed "swizzledStore source too short")
      st ← match pv with
        | .ptr cell path => storePtr st cell (path ++ [.index k]) x
        | .bptr b e path => storeBuf c st b e (path ++ [.index k]) x
        | _ => throw (.unsupported "swizzledStore through this pointer")
    return (none, st)
  | .other "bitfieldExtract", [v, off, cnt] =>
    match ← ev v, (← ev off).asIndex?, (← ev cnt).asIndex? with
    | .int w s x, some o, some k =>
      let o := o.toNat % (w + 1)
      let k := k.toNat
      let bits := (x.toNat / 2 ^ o) % 2 ^ k
      let r : Int := if s ∧ k > 0 ∧ bits.testBit (k - 1) then (bits : Int) - 2 ^ k else bits
      return (some (.int w s (BitVec.ofInt w r)), st)
    | _, _, _ => throw (.malformed "bitfieldExtract operands")
  | .other "bitfieldInsert", [base, ins, off, cnt] =>
    match ← ev base, ← ev ins, (← ev off).asIndex?, (← ev cnt).asIndex? with
    | .int w s x, .int _ _ y, some o, some k =>
      let o := o.toNat
      let k := k.toNat
      let mask := (2 ^ k - 1) * 2 ^ o
      let r := (x.toNat - (x.toNat &&& mask)) + ((y.toNat * 2 ^ o) &&& mask)
      return (some (.int w s (BitVec.ofNat w r)), st)
    | _, _, _, _ => throw (.malformed "bitfieldInsert operands")
  | .other "nonUniformResourceIndex", [x] => return (some (← ev x), st)
  | .other "sizedBufferToUnsizedBuffer", [x] => return (some (← ev x), st)
  | .other "DebugVar", _ =>
    let cell := st.store.size
    return (some (.ptr cell []), { st with store := st.store.push (undefOf c.structFields 16 (ptrPointee i.ty)) })
  | .other name, _ =>
    if noEffectOps.contains name then return (none, st)
    else throw (.unsupported s!"op {name}")
  | op, _ => throw (.malformed s!"{op.name} with {i.args.length} operands")

def bindParams (params : List (String × Ty)) (args : List Val) (env : Env) : Res Env :=
  if params.length = args.length then
    .ok ((params.zip args).foldl (fun e ((n, _), v) => e.insert n v) env)
  else .error (.malformed "branch argument count does not match block parameters")

def caseTarget (v : Val) (cases : List (Val × String)) (dflt : String) : String :=
  match v, cases.find? (fun (cv, _) => match v, cv with
    | .int _ _ a, .int _ _ b => a.toNat == b.toNat
    -- A `switch` on an `enum : bool` keeps its bool selector and bool case labels on the
    -- C-family targets (tests/language-feature/interfaces/enum-bool-switch.slang, CPP checks).
    | .bool a, .bool b => a == b
    | _, _ => false) with
  | _, some (_, b) => b
  | _, none => dflt

/-- Store through any pointer value. -/
def storeAny (c : Ctx) (st : St) (p : Val) (x : Val) : Res St :=
  match p with
  | .ptr cell path => storePtr st cell path x
  | .bptr b e path => storeBuf c st b e path x
  | _ => .error (.unsupported "store through this pointer")

/-- C `frexp`: zero, NaN and infinities are returned unchanged with exponent 0. -/
def frexpC (d : Float) : Float × Int := if d == 0 ∨ d.isNaN ∨ d.isInf then (d, 0) else d.frExp

/-- Run a `GenericAsm` prelude function (see `Intrinsics`). Three of them write through
pointer parameters: `F64_asuint(d, &lo, &hi)`, `F32_modf(x, &ip)` and `F32_frexp(x, &e)`
(prelude/slang-cpp-scalar-intrinsics.h:552-558, :272-281). -/
def asmCall (c : Ctx) (st : St) (name : String) (ret : Ty) (args : List Val) : Res (Val × St) :=
  match name, args with
  | "asuint", [.f64 d, plo, phi] => do
    let bits := d.toBits.toNat
    let st ← storeAny c st plo (.int 32 false (BitVec.ofNat 32 bits))
    let st ← storeAny c st phi (.int 32 false (BitVec.ofNat 32 (bits / 2 ^ 32)))
    pure (.void, st)
  | "modf", [.f32 v, p] => do
    let ip := Intrinsics.truncF v.toFloat
    pure (.f32 (v.toFloat - ip).toFloat32, ← storeAny c st p (.f32 ip.toFloat32))
  | "modf", [.f64 v, p] => do
    let ip := Intrinsics.truncF v
    pure (.f64 (v - ip), ← storeAny c st p (.f64 ip))
  | "frexp", [.f32 v, p] => do
    let (m, e) := frexpC v.toFloat
    pure (.f32 m.toFloat32, ← storeAny c st p (.int 32 true (BitVec.ofInt 32 e)))
  | "frexp", [.f64 v, p] => do
    let (m, e) := frexpC v
    pure (.f64 m, ← storeAny c st p (.int 32 true (BitVec.ofInt 32 e)))
  | _, _ => do
    let (v, notes) ← Intrinsics.apply name ret args
    pure (v, notes.foldl St.note st)

mutual
/-- Call function `fname` with argument values `args`. -/
def callFunc : Nat → Ctx → String → List Val → St → Res (Val × St)
  | 0, _, _, _, _ => .error .outOfFuel
  | n+1, c, fname, args, st =>
    match c.mod.findFunc? fname with
    | none => .error (.malformed s!"call to unknown %{fname}")
    | some f =>
      match f.blocks with
      | [] => .error (.unsupported s!"call to bodiless function {f.hint.getD fname}")
      | b :: _ =>
        match bindParams b.params args {} with
        | .error e => .error e
        | .ok env => runBlock n c f env b st

/-- Run block `b` of `f` and everything after it until the function returns. -/
def runBlock : Nat → Ctx → Func → Env → Block → St → Res (Val × St)
  | 0, _, _, _, _, _ => .error .outOfFuel
  | n+1, c, f, env, b, st =>
    match execInsts n c env b.insts st with
    | .error e => .error e
    | .ok (env, st) =>
      let goto (t : String) (args : List Operand) : Res (Val × St) :=
        match f.findBlock? t, args.mapM (evalOperand c env) with
        | none, _ => .error (.malformed s!"branch to unknown block %{t}")
        | _, .error e => .error e
        | some tb, .ok vs =>
          match bindParams tb.params vs env with
          | .error e => .error e
          | .ok env' => runBlock n c f env' tb st
      match b.term with
      | .ret v => (evalOperand c env v).map (·, st)
      | .br t args => goto t args
      | .loop t _ _ args => goto t args
      | .ifElse cnd t e _ | .condBr cnd t e =>
        match evalOperand c env cnd with
        | .ok (.bool true) => goto t []
        | .ok (.bool false) => goto e []
        | .ok .undef => .error (.ub "branch on an uninitialized condition")
        | .ok _ => .error (.malformed "branch condition is not a bool")
        | .error e => .error e
      | .switch v _ dflt cases =>
        match evalOperand c env v, cases.mapM (fun (o, b) => (evalOperand c env o).map (·, b)) with
        | .ok .undef, _ => .error (.ub "switch on an uninitialized value")
        | .ok x, .ok cs => goto (caseTarget x cs dflt) []
        | .error e, _ => .error e
        | _, .error e => .error e
      | .asm t =>
        match Intrinsics.parseTemplate t with
        | none => .error (.unsupported s!"GenericAsm template {t}")
        | some (name, idxs) =>
          let arg (k : Nat) : Res Val := match b.params[k]? with
            | some (p, _) => lookupName c env p
            | none => .error (.malformed s!"GenericAsm parameter ${k}")
          match idxs.mapM arg with
          | .error e => .error e
          | .ok args => asmCall c st name f.retTy args
      | .unreachable => .error (.ub "reached `unreachable`")
      | .missingReturn => .error (.ub "reached `missingReturn` (function ends without return)")
      | .other name => .error (.unsupported s!"term {name}")

/-- Run a straight-line list of instructions. -/
def execInsts : Nat → Ctx → Env → List Inst → St → Res (Env × St)
  | 0, _, _, _, _ => .error .outOfFuel
  | _+1, _, env, [], st => .ok (env, st)
  | n+1, c, env, i :: is, st =>
    match execInst n c env i st with
    | .error e => .error e
    | .ok (v?, st) =>
      let env := match i.res, v? with
        | some r, some v => env.insert r v
        | _, _ => env
      execInsts n c env is st

/-- Run one instruction; `call` recurses into `callFunc`. -/
def execInst : Nat → Ctx → Env → Inst → St → Res (Option Val × St)
  | 0, _, _, _, _ => .error .outOfFuel
  | n+1, c, env, i, st =>
    match i.op, i.args with
    | .call, .ref g :: rest =>
      match rest.mapM (evalOperand c env) with
      | .error e => .error e
      | .ok vs => (callFunc n c g vs st).map fun (v, st) => (some v, st)
    | .call, _ => .error (.unsupported "call through a non-name callee")
    | _, _ => stepInst c env i st
end

/-- Evaluate module-scope `let` instructions, starting from `init` (bindings made by the
driver, such as shader parameters and global variables). They may refer to each other in any
order, so we iterate until no more can be evaluated; those that fail stay unbound (an error is
raised only if a function uses one). -/
def evalGlobals (m : Module) (init : Env := {}) (fuel : Nat := 1000000) : Env := Id.run do
  let mut env : Env := init
  let mut pending := m.globals
  for _ in [0:m.globals.length + 1] do
    let c : Ctx := { mod := m, globals := env }
    let mut rest := []
    for i in pending do
      -- A module-scope `call` (a constant initialized by a function) is evaluated like any
      -- other call; the temporary store it uses is discarded.
      match i.res, execInst fuel c {} i {} with
      | some r, .ok (some v, _) => env := env.insert r v
      | _, _ => rest := i :: rest
    pending := rest.reverse
  return env

/-- Allocate a cell for every `global_var` and run its initializer, if it has one (the
initializer is a block list ending in `return_val`, like a function body without parameters).
A global variable without an initializer starts uninitialized. Returns the context with the
variables bound to pointers to their cells. -/
def initGlobalVars (fuel : Nat) (c : Ctx) (st : St) : Res (Ctx × St) := do
  let mut c := c
  let mut st := st
  for (name, ty, _) in c.mod.gvars do
    let cell := st.store.size
    st := { st with store := st.store.push (undefOf c.structFields 16 ty) }
    c := { c with globals := c.globals.insert name (.ptr cell []) }
  for (name, _, blocks) in c.mod.gvars do
    match blocks with
    | [] => pure ()
    | b :: _ =>
      let f : Func := { name := name, hint := none, isEntry := false, retTy := .void, blocks }
      let (v, st') ← runBlock fuel c f {} b st
      st := st'
      match c.globals[name]? with
      | some (.ptr cell _) => st := { st with store := st.store.set! cell v }
      | _ => pure ()
  return (c, st)

def Module.entry? (m : Module) : Option Func :=
  match m.funcs.find? (·.isEntry) with
  | some f => some f
  | none => m.funcs.find? (·.hint == some "main")

/-- Run the entry point with `fuel`. An entry point with two parameters receives
`(argc, argv)` with `argv` pointing at the strings `args`, as slangi passes them
(tools/slangi/main.cpp:142-160: the file name and the arguments after it). -/
def runModule (m : Module) (fuel : Nat) (args : List String := []) (uninitOnes := false) :
    Res (Val × St) :=
  match m.entry? with
  | none => .error (.malformed "no entry point")
  | some f =>
    let c : Ctx := { mod := m, globals := evalGlobals m, uninitOnes }
    match f.blocks with
    | b :: _ =>
      match (b.params.map (·.2) : List Ty) with
      | [] => do
        let (c, st) ← initGlobalVars fuel c {}
        callFunc fuel c f.name [] st
      | [Ty.int 32 true, Ty.ptr Ty.str] => do
        let st : St := { store := #[.arr (args.map .str)] }
        let (c, st) ← initGlobalVars fuel c st
        callFunc fuel c f.name [.int 32 true (BitVec.ofNat 32 args.length), .ptr 0 [.index 0]] st
      | _ => .error (.unsupported "entry point with parameters other than (argc, argv) (no compute-dispatch or buffer model)")
    | [] => .error (.unsupported "entry point without a body")

end Slang.IR

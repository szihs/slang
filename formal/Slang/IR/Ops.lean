/-
Meaning of the pure (store-free) IR instructions: arithmetic, comparisons, logic, casts,
aggregate construction and access. Compiler at `986e2f3d82`.

Sources, in the order the task allows:

* SPEC = Slang specification, github.com/shader-slang/spec at commit 969c10ab (2026-12-09),
  files under `specification/`. The IR opcodes are the lowering of the source operators, so
  the source operator's definition is the IR instruction's meaning (the lowering is
  one-to-one for these: `add` for `+`, `irem` for `%`, `shl` for `<<`, ...).
* LUA = `source/slang/ir/slang-ir-insts.lua` (operand names and comments).
* VM = `source/slang/slang-vm-inst-impl.cpp` (what `slangi` executes), used only where the
  spec says nothing; such instructions are on the "meaning defined only by implementation"
  list in the report, and the choice is marked IMPL below.

Values are as in `Slang.IR.Syntax`. An integer value carries the width and signedness of its
IR type. Errors distinguish undefined behaviour (`ub`), a construct the model does not cover
(`unsupported`), and IR that does not have the shape the instruction requires (`malformed`).
-/
import Slang.IR.Syntax
import Slang.IR.FloatBits

namespace Slang.IR

inductive Err where
  | outOfFuel
  | ub (msg : String)
  | unsupported (what : String)
  | malformed (msg : String)
  deriving Repr, Inhabited

def Err.show : Err → String
  | .outOfFuel => "out of fuel"
  | .ub m => s!"undefined behaviour: {m}"
  | .unsupported w => s!"unsupported: {w}"
  | .malformed m => s!"malformed IR: {m}"

abbrev Res := Except Err

/-! ## Integers -/

/-- The value of an integer of width `w` read with signedness `s`. -/
def intValue (s : Bool) {w : Nat} (v : BitVec w) : Int := if s then v.toInt else v.toNat

/-- Shift amount after the IMPL masking: the count as a 64-bit unsigned value, masked to
`w - 1` (VM `maskShiftCount`, slang-vm-inst-impl.cpp:68). Only reached when the amount is
negative or at least `w`; SPEC expressions-operators.md:120-131 leaves those unspecified. -/
def maskedShift (w : Nat) (amount : Int) : Nat :=
  (BitVec.ofInt 64 amount).toNat % w

/-- Integer binary operation on two operands of the same width `w` and signedness `s`.

* `add`, `sub`, `mul` wrap (SPEC types-fundamental.md:82).
* `div` truncates and `irem` takes the sign of the dividend
  (SPEC expressions-operators.md:64-77); by zero is undefined behaviour. Signed `MIN / -1`
  is unspecified (same place); we return `MIN` and `MIN % -1 = 0`, which is what
  `BitVec.sdiv`/`BitVec.srem` give and what the VM does (slang-vm-inst-impl.cpp:57-66, 120-127).
* `and`/`or`/`xor` are bitwise (SPEC expressions-operators.md:111-119).
* comparisons use the signedness of the operands' type.

Shifts are in `intShift` (their amount may have another type). -/
def intBin (op : BinOp) (w : Nat) (s : Bool) (a b : BitVec w) : Res Val :=
  match op with
  | .add => .ok (.int w s (a + b))
  | .sub => .ok (.int w s (a - b))
  | .mul => .ok (.int w s (a * b))
  | .div =>
    if b = 0 then .error (.ub "integer division by zero")
    else .ok (.int w s (if s then a.sdiv b else a.udiv b))
  | .irem =>
    if b = 0 then .error (.ub "integer remainder by zero")
    else .ok (.int w s (if s then a.srem b else a.umod b))
  | .bitAnd => .ok (.int w s (a &&& b))
  | .bitOr => .ok (.int w s (a ||| b))
  | .bitXor => .ok (.int w s (a ^^^ b))
  | .eq => .ok (.bool (a == b))
  | .ne => .ok (.bool (a != b))
  | .lt => .ok (.bool (if s then a.slt b else a.ult b))
  | .le => .ok (.bool (if s then a.sle b else a.ule b))
  | .gt => .ok (.bool (if s then b.slt a else b.ult a))
  | .ge => .ok (.bool (if s then b.sle a else b.ule a))
  | .logicalAnd | .logicalOr => .error (.unsupported "logicalAnd/logicalOr on integers")
  | .frem => .error (.malformed "frem on integers")
  | .shl | .shr => .error (.malformed "shift routed to intBin")

/-- Shifts. SPEC expressions-operators.md:120-127 defines `<<` and `>>` as shifting all bits;
whether `>>` on a signed type is arithmetic is not stated there: we use an arithmetic shift for
signed and a logical one for unsigned types (IMPL: VM `ShrScalarFunc` uses C++ `>>`, which is
arithmetic on signed types since C++20; the C++ emitter does the same). An amount that is
negative or at least the width is unspecified; we mask it (IMPL, `maskedShift`). -/
def intShift (op : BinOp) (w : Nat) (s : Bool) (a : BitVec w) (amount : Int) : Res Val :=
  let k : Nat := if 0 ≤ amount ∧ amount < w then amount.toNat else maskedShift w amount
  match op with
  | .shl => .ok (.int w s (a <<< k))
  | .shr => .ok (.int w s (if s then a.sshiftRight k else a >>> k))
  | _ => .error (.malformed "intShift on a non-shift op")

/-- True when the shift amount is outside `[0, w)`, i.e. the result is unspecified. -/
def shiftUnspecified (w : Nat) (amount : Int) : Bool := !(0 ≤ amount ∧ amount < w)

/-! ## Floats (execution only) -/

def f32Bin (op : BinOp) (a b : Float32) : Res Val :=
  match op with
  | .add => .ok (.f32 (a + b)) | .sub => .ok (.f32 (a - b))
  | .mul => .ok (.f32 (a * b)) | .div => .ok (.f32 (a / b))
  | .frem => .ok (.f32 (FloatBits.fmod a.toFloat b.toFloat).toFloat32)
  | .eq => .ok (.bool (a == b)) | .ne => .ok (.bool (a != b))
  | .lt => .ok (.bool (a < b)) | .le => .ok (.bool (a ≤ b))
  | .gt => .ok (.bool (b < a)) | .ge => .ok (.bool (b ≤ a))
  | _ => .error (.unsupported s!"{op.name} on float")

def f64Bin (op : BinOp) (a b : Float) : Res Val :=
  match op with
  | .add => .ok (.f64 (a + b)) | .sub => .ok (.f64 (a - b))
  | .mul => .ok (.f64 (a * b)) | .div => .ok (.f64 (a / b))
  | .frem => .ok (.f64 (FloatBits.fmod a b))
  | .eq => .ok (.bool (a == b)) | .ne => .ok (.bool (a != b))
  | .lt => .ok (.bool (a < b)) | .le => .ok (.bool (a ≤ b))
  | .gt => .ok (.bool (b < a)) | .ge => .ok (.bool (b ≤ a))
  | _ => .error (.unsupported s!"{op.name} on double")

/-- binary16 operations: computed exactly enough in binary64 and rounded once (FloatBits). -/
def f16Bin (op : BinOp) (a b : BitVec 16) : Res Val :=
  let x := FloatBits.doubleOfHalf a
  let y := FloatBits.doubleOfHalf b
  let h (r : Float) : Val := .f16 (FloatBits.halfOfDouble r)
  match op with
  | .add => .ok (h (x + y)) | .sub => .ok (h (x - y))
  | .mul => .ok (h (x * y)) | .div => .ok (h (x / y))
  | .frem => .ok (h (FloatBits.fmod x y))
  | _ => f64Bin op x y

/-! ## Scalars and vectors -/

/-- Binary operation on two scalars. Bool `and`/`or`/`xor` and `logicalAnd`/`logicalOr` are
the Boolean operations (SPEC expressions-operators.md:100-117); `&&`/`||` on scalars have
already been turned into control flow by the front end, so the IR instruction is the plain
Boolean function. -/
def scalarBin (op : BinOp) : Val → Val → Res Val
  | .int w s a, .int w' s' b =>
    match op with
    | .shl | .shr => intShift op w s a (intValue s' b)
    | _ =>
      if h : w' = w then
        if s = s' then intBin op w s a (h ▸ b)
        else .error (.malformed s!"{op.name} on integers of different signedness")
      else .error (.malformed s!"{op.name} on integers of widths {w} and {w'}")
  | .bool a, .bool b =>
    match op with
    | .bitAnd | .logicalAnd => .ok (.bool (a && b))
    | .bitOr | .logicalOr => .ok (.bool (a || b))
    | .bitXor | .ne => .ok (.bool (a != b))
    | .eq => .ok (.bool (a == b))
    | _ => .error (.unsupported s!"{op.name} on bool")
  | .f32 a, .f32 b => f32Bin op a b
  | .f64 a, .f64 b => f64Bin op a b
  | .f16 a, .f16 b => f16Bin op a b
  | .undef, _ | _, .undef => .error (.ub "use of an uninitialized value")
  | _, _ => .error (.unsupported s!"{op.name} on these operand kinds")

/-- Elementwise lifting of a binary function over one level of `arr`, with scalar broadcast on
either side (the VM's `GeneralBinaryVectorFunc`, slang-vm-inst-impl.cpp:173, also broadcasts). -/
def liftBin (f : Val → Val → Res Val) : Val → Val → Res Val
  | .arr xs, .arr ys =>
    if xs.length = ys.length then ((xs.zip ys).mapM fun (x, y) => f x y).map .arr
    else .error (.malformed s!"vector operands of lengths {xs.length} and {ys.length}")
  | .arr xs, y => (xs.mapM (f · y)).map .arr
  | x, .arr ys => (ys.mapM (f x ·)).map .arr
  | x, y => f x y

/-- Binary instruction on scalars, vectors (one level) and matrices (two levels). -/
def evalBin (op : BinOp) : Val → Val → Res Val := liftBin (liftBin (scalarBin op))

/-- Unary operations. `neg` on integers wraps (SPEC types-fundamental.md:82); `not` is
Boolean negation, on an integer it reads the integer as `!= 0` (SPEC
expressions-operators.md:99); `bitnot` flips every bit (SPEC expressions-operators.md:108). -/
def scalarUn (op : UnOp) : Val → Res Val
  | .int w s a => match op with
    | .neg => .ok (.int w s (-a))
    | .bitNot => .ok (.int w s (~~~a))
    | .not => .ok (.bool (a == 0))
  | .bool b => match op with
    | .not => .ok (.bool (!b))
    | _ => .error (.unsupported "neg/bitnot on bool")
  | .f32 x => match op with
    | .neg => .ok (.f32 (-x))
    | _ => .error (.unsupported "not/bitnot on float")
  | .f64 x => match op with
    | .neg => .ok (.f64 (-x))
    | _ => .error (.unsupported "not/bitnot on double")
  | .f16 b => match op with
    | .neg => .ok (.f16 (b ^^^ 0x8000))
    | _ => .error (.unsupported "not/bitnot on half")
  | .undef => .error (.ub "use of an uninitialized value")
  | _ => .error (.unsupported "unary op on this operand kind")

/-- Elementwise lifting of a unary function over one level of `arr`. -/
def liftUn (f : Val → Res Val) : Val → Res Val
  | .arr xs => (xs.mapM f).map .arr
  | x => f x

def evalUn (op : UnOp) : Val → Res Val := liftUn (liftUn (scalarUn op))

/-! ## Conversions -/

/-- Scalar element type of a (vector/matrix of) scalar type. -/
def Ty.scalar : Ty → Ty
  | .vec t _ => t.scalar
  | .mat t _ _ _ => t.scalar
  | t => t

/-- Integer-to-integer conversion, SPEC expressions-conversions.md:51-60: extend by the
source signedness to the target width or drop high bits, then keep the bits. -/
def intConvert {w : Nat} (s : Bool) (v : BitVec w) (w' : Nat) (s' : Bool) : Val :=
  .int w' s' (if s then v.signExtend w' else v.setWidth w')

/-- Truncate a double toward zero and convert to an integer of width `w`; `none` when the
value is NaN or out of range (SPEC expressions-conversions.md:46 defines only rounding toward
zero, not the out-of-range case). -/
def floatToIntExact? (x : Float) (w : Nat) (s : Bool) : Option Int :=
  if x.isNaN || x.isInf then none
  else
    let t := if x < 0 then -((-x).floor) else x.floor
    -- `t` is integral and finite; decompose it exactly through its bits
    let bits := t.toBits.toNat
    let neg := bits / 2^63 % 2 == 1
    let e := (bits / 2^52) % 2^11
    let frac := bits % 2^52
    let mag : Int :=
      if e == 0 then 0
      else
        let m := frac + 2^52
        if e ≥ 1075 then (m * 2^(e - 1075) : Nat) else (m / 2^(1075 - e) : Nat)
    let i := if neg then -mag else mag
    let lo : Int := if s then -(2^(w-1) : Nat) else 0
    let hi : Int := if s then (2^(w-1) : Nat) - 1 else (2^w : Nat) - 1
    if lo ≤ i ∧ i ≤ hi then some i else none

/-- Saturating fallback for an out-of-range float-to-int conversion (IMPL choice; the VM uses
`static_cast`, which is undefined behaviour in C++ for these inputs). NaN goes to 0. -/
def floatToIntSat (x : Float) (w : Nat) (s : Bool) : Int :=
  let lo : Int := if s then -(2^(w-1) : Nat) else 0
  let hi : Int := if s then (2^(w-1) : Nat) - 1 else (2^w : Nat) - 1
  if x.isNaN then 0 else if x < 0 then lo else hi

def Val.toDouble? : Val → Option Float
  | .f32 x => some x.toFloat
  | .f64 x => some x
  | .f16 b => some (FloatBits.doubleOfHalf b)
  | _ => none

/-- Conversions to the scalar type `t`. Sources: SPEC expressions-conversions.md:38-60 for
bool/int/float conversions (int to float and float to float round to nearest here, the spec
says the rounding is implementation-defined). `bitCast` keeps the bits (LUA `bitCast`,
SPEC expressions-conversions.md:470 "underlying bit patterns"). -/
def scalarCast (op : CastOp) (t : Ty) (v : Val) : Res Val :=
  match op, v, t with
  | _, .undef, _ => .error (.ub "use of an uninitialized value")
  -- int <-> int, bool <-> int
  | .intCast, .int _ s x, .int w' s' => .ok (intConvert s x w' s')
  | .intCast, .bool b, .int w' s' => .ok (.int w' s' (if b then 1 else 0))
  | .intCast, .int _ _ x, .bool => .ok (.bool (x != 0))
  | .intCast, .bool b, .bool => .ok (.bool b)
  -- int -> float
  | .castIntToFloat, .int _ s x, .float 32 =>
    .ok (.f32 (Float32.ofInt (intValue s x)))
  | .castIntToFloat, .int _ s x, .float 64 => .ok (.f64 (Float.ofInt (intValue s x)))
  | .castIntToFloat, .int _ s x, .float 16 =>
    .ok (.f16 (FloatBits.halfOfDouble (Float.ofInt (intValue s x))))
  | .castIntToFloat, .bool b, .float 32 => .ok (.f32 (if b then 1 else 0))
  | .castIntToFloat, .bool b, .float 64 => .ok (.f64 (if b then 1 else 0))
  | .castIntToFloat, .bool b, .float 16 => .ok (.f16 (FloatBits.halfOfDouble (if b then 1 else 0)))
  -- float -> int
  | .castFloatToInt, v, .int w s =>
    match v.toDouble? with
    | some x =>
      let i := (floatToIntExact? x w s).getD (floatToIntSat x w s)
      .ok (.int w s (BitVec.ofInt w i))
    | none => .error (.malformed "castFloatToInt of a non-float")
  | .castFloatToInt, v, .bool =>
    match v.toDouble? with
    | some x => .ok (.bool (x != 0))
    | none => .error (.malformed "castFloatToInt of a non-float")
  -- float -> float
  | .floatCast, v, .float 32 => match v.toDouble? with
    | some x => .ok (.f32 x.toFloat32)
    | none => .error (.malformed "floatCast of a non-float")
  | .floatCast, v, .float 64 => match v.toDouble? with
    | some x => .ok (.f64 x)
    | none => .error (.malformed "floatCast of a non-float")
  | .floatCast, v, .float 16 => match v.toDouble? with
    | some x => .ok (.f16 (FloatBits.halfOfDouble x))
    | none => .error (.malformed "floatCast of a non-float")
  -- bit casts
  | .bitCast, .int w _ x, .int w' s' =>
    if w = w' then .ok (.int w' s' (x.setWidth w')) else .error (.malformed "bitCast width")
  | .bitCast, .f32 x, .int 32 s' => .ok (.int 32 s' (BitVec.ofNat 32 x.toBits.toNat))
  | .bitCast, .f64 x, .int 64 s' => .ok (.int 64 s' (BitVec.ofNat 64 x.toBits.toNat))
  | .bitCast, .int 32 _ x, .float 32 => .ok (.f32 (Float32.ofBits x.toNat.toUInt32))
  | .bitCast, .int 64 _ x, .float 64 => .ok (.f64 (Float.ofBits x.toNat.toUInt64))
  | .bitCast, .f16 x, .int 16 s' => .ok (.int 16 s' x)
  | .bitCast, .int 16 _ x, .float 16 => .ok (.f16 x)
  | .bitCast, .f16 x, .float 16 => .ok (.f16 x)
  | .bitCast, .f32 x, .float 32 => .ok (.f32 x)
  | .bitCast, .f64 x, .float 64 => .ok (.f64 x)
  | op, _, _ => .error (.unsupported s!"cast {repr op} to {repr t}")

def evalCast (op : CastOp) (t : Ty) : Val → Res Val :=
  liftUn (liftUn (scalarCast op t.scalar))

/-- True when a float-to-int conversion has no value in the spec (NaN, infinite, out of range). -/
def castUnspecified (op : CastOp) (t : Ty) (v : Val) : Bool :=
  match op, t.scalar, v.toDouble? with
  | .castFloatToInt, .int w s, some x => (floatToIntExact? x w s).isNone
  | _, _, _ => false

/-! ## Default values -/

/-- The zero value of a type (`defaultConstruct`; also the value we pick for
`LoadFromUninitializedMemory`, LUA slang-ir-insts.lua:1009-1025: "might evaluate to an
arbitrary value of its type"). Struct fields come from `structs`. `fuel` bounds the
nesting depth. -/
def zeroOf (structs : String → Option (List (String × Ty))) : Nat → Ty → Option Val
  | 0, _ => none
  | _+1, .int w s => some (.int w s 0)
  | _+1, .bool => some (.bool false)
  | _+1, .float 32 => some (.f32 0)
  | _+1, .float 64 => some (.f64 0)
  | _+1, .float 16 => some (.f16 0)
  | n+1, .vec t k => (zeroOf structs n t).map fun z => .arr (List.replicate k z)
  | n+1, .arr t k => (zeroOf structs n t).map fun z => .arr (List.replicate k z)
  | n+1, .mat t r c _ => (zeroOf structs n t).map fun z => .arr (List.replicate r (.arr (List.replicate c z)))
  | n+1, .named s => do
    let fs ← structs s
    let vs ← fs.mapM fun (k, t) => (zeroOf structs n t).map (k, ·)
    return .struct vs
  | _+1, .void => some .void
  | _, _ => none

/-- The contents of a fresh `var` of type `t`: the shape of `t` with `undef` leaves, so that a
store into one field of a fresh struct variable has a place to go. -/
def undefOf (structs : String → Option (List (String × Ty))) : Nat → Ty → Val
  | 0, _ => .undef
  | n+1, .vec t k => .arr (List.replicate k (undefOf structs n t))
  | n+1, .arr t k => .arr (List.replicate k (undefOf structs n t))
  | n+1, .mat t r c _ => .arr (List.replicate r (.arr (List.replicate c (undefOf structs n t))))
  | n+1, .named s => match structs s with
    | some fs => .struct (fs.map fun (k, t) => (k, undefOf structs n t))
    | none => .undef
  | _, _ => .undef

/-! ## Aggregates and paths -/

def Val.get? : Val → PathElem → Option Val
  | .arr xs, .index i => xs[i]?
  | .struct fs, .field k => (fs.find? (·.1 == k)).map (·.2)
  | _, _ => none

def Val.getPath? (v : Val) : List PathElem → Option Val
  | [] => some v
  | p :: ps => (v.get? p).bind (·.getPath? ps)

def Val.setPath? : Val → List PathElem → Val → Option Val
  | _, [], x => some x
  | .arr xs, .index i :: ps, x =>
    if h : i < xs.length then
      (xs[i].setPath? ps x).map fun y => .arr (xs.set i y)
    else none
  | .struct fs, .field k :: ps, x =>
    match fs.find? (·.1 == k) with
    | some (_, old) => (old.setPath? ps x).map fun y =>
        .struct (fs.map fun (k', v) => if k' == k then (k', y) else (k', v))
    | none => none
  | _, _, _ => none

/-- Flatten the operands of `makeVector`, which may be scalars or vectors. -/
def flattenVec : List Val → List Val
  | [] => []
  | .arr xs :: rest => xs ++ flattenVec rest
  | x :: rest => x :: flattenVec rest

def chunk (n : Nat) (xs : List Val) : List (List Val) :=
  if n = 0 then [xs] else
  let rec go (fuel : Nat) (xs : List Val) : List (List Val) :=
    match fuel with
    | 0 => []
    | f+1 => if xs.isEmpty then [] else xs.take n :: go f (xs.drop n)
  go xs.length xs

end Slang.IR

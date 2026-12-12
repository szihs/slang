/-
Meaning of the core-module functions whose body is `GenericAsm("<template>")` on the CPU
target. The template names a C++ prelude function: `$P_max($0, $1)` is `F32_max`, `I32_max`,
... chosen by the parameter type (`$P`), with `$k` the k-th parameter.

Sources, compiler `986e2f3d82`:
* what each function computes: the HLSL intrinsic of that name (user guide,
  docs/user-guide/a3-02-reference-capability-atoms.md lists them only by capability, so the
  meaning is the HLSL one) and its CPU implementation in prelude/slang-cpp-scalar-intrinsics.h:
  - `F32_min/F32_max` = `fminf/fmaxf` (:247-258): a NaN operand yields the other operand;
  - `I32_min/I32_max` = `a < b ? a : b` / `a > b ? a : b` (:1179-1186);
  - `F32_sign` returns an `int` -1/0/1 (:304-307), `F32_frac(f) = f - floor(f)` (:308-311),
    `F32_rsqrt(f) = 1/sqrt(f)` (:300-303), `F32_round = roundf` (half away from zero, :148);
  - `I32_abs(f) = f < 0 ? -f : f` (:1174-1177; C++ UB at INT_MIN, recorded as a note);
  - `U32_firstbitlow/high` return `~0u` for 0 (:1120-1160); `I32_firstbithigh` complements a
    negative argument first (:1215-1220);
  - `F64_asuint(d, &lo, &hi)` splits the bits (:552-558);
* libm functions (`sinf`, `powf`, ...) are evaluated with Lean's `Float32`/`Float` functions,
  which call the host libm; transcendental results are therefore as exact as the host's libm.

Vector arguments are handled element by element (the prelude's vector versions are loops over
the scalar function, prelude/slang-cpp-types.h).
-/
import Slang.IR.Ops
import Slang.IR.FloatBits

namespace Slang.IR.Intrinsics

open Slang.IR

/-- Split `$P_name($0, $1)` / `name($0)` into the function name (without `$P_`) and the
parameter indices. -/
def parseTemplate (t : String) : Option (String × List Nat) := do
  let cs := t.toList
  let i ← cs.findIdx? (· == '(')
  if cs.getLast? != some ')' then none
  let head := String.ofList (cs.take i)
  let inner := String.ofList ((cs.drop (i + 1)).dropLast)
  let name := if head.startsWith "$P_" then String.ofList (head.toList.drop 3) else head
  let parts := (inner.splitOn ",").map (fun a => String.ofList (a.toList.filter (· != ' ')))
  let args ← if inner.toList.all (· == ' ') then some [] else
    parts.mapM fun a => if a.startsWith "$" then (String.ofList (a.toList.drop 1)).toNat? else none
  some (name, args)

def f16Of (d : Float) : Val := .f16 (FloatBits.halfOfDouble d)

/-- Apply a float function at the operand's precision (half computed in double, rounded once). -/
def fl1 (f32 : Float32 → Float32) (f64 : Float → Float) : Val → Res Val
  | .f32 x => .ok (.f32 (f32 x))
  | .f64 x => .ok (.f64 (f64 x))
  | .f16 x => .ok (f16Of (f64 (FloatBits.doubleOfHalf x)))
  | _ => .error (.malformed "float intrinsic on a non-float")

def fl2 (f32 : Float32 → Float32 → Float32) (f64 : Float → Float → Float) : Val → Val → Res Val
  | .f32 x, .f32 y => .ok (.f32 (f32 x y))
  | .f64 x, .f64 y => .ok (.f64 (f64 x y))
  | .f16 x, .f16 y => .ok (f16Of (f64 (FloatBits.doubleOfHalf x) (FloatBits.doubleOfHalf y)))
  | _, _ => .error (.malformed "float intrinsic operands")

def asDouble : Val → Option Float
  | .f32 x => some x.toFloat
  | .f64 x => some x
  | .f16 x => some (FloatBits.doubleOfHalf x)
  | _ => none

def fminC (x y : Float) : Float := if x.isNaN then y else if y.isNaN then x else if x < y then x else y
def fmaxC (x y : Float) : Float := if x.isNaN then y else if y.isNaN then x else if x > y then x else y
def f32min (x y : Float32) : Float32 := if x.isNaN then y else if y.isNaN then x else if x < y then x else y
def f32max (x y : Float32) : Float32 := if x.isNaN then y else if y.isNaN then x else if x > y then x else y

def truncF (x : Float) : Float := if x < 0 then x.ceil else x.floor

def popcount (w : Nat) (v : Nat) : Nat := ((List.range w).filter (fun i => v.testBit i)).length

def lowBit? (w v : Nat) : Option Nat := (List.range w).find? (fun i => v.testBit i)
def highBit? (w v : Nat) : Option Nat := ((List.range w).reverse).find? (fun i => v.testBit i)

def reverseBits (w v : Nat) : Nat :=
  (List.range w).foldl (fun acc i => if v.testBit i then acc + 2 ^ (w - 1 - i) else acc) 0

/-- Element type of a result type (for vectors, the element). -/
def elemTy : Ty → Ty
  | .vec t _ => t
  | t => t

/-- The CPU prelude's `f32tof16` on the Float32 bit pattern `inBits`
(prelude/slang-cpp-scalar-intrinsics.h:582-614). NaN keeps its top ten payload bits and
stays a NaN when they are all zero; finite values round to nearest even. -/
def preludeF32ToF16 (inBits : Nat) : Nat :=
  let sign := (inBits / 65536) % 65536 &&& 0x8000
  let exponent := (inBits / 8388608) % 256
  let fraction := inBits % 8388608
  if exponent == 255 then
    let payload := fraction / 8192
    sign ||| 0x7c00 ||| payload ||| (if payload == 0 && fraction != 0 then 1 else 0)
  else if exponent > 142 then sign ||| 0x7c00
  else if exponent < 102 then sign
  else
    let significand := fraction ||| 0x00800000
    let shift := if exponent < 113 then 126 - exponent else 13
    let result := (if exponent < 113 then 0 else (exponent - 113) * 1024) + significand / 2 ^ shift
    let remainder := significand % 2 ^ shift
    let halfway := 2 ^ (shift - 1)
    let result := result + (if remainder > halfway || (remainder == halfway && result % 2 == 1) then 1 else 0)
    sign ||| result

/-- Scalar meaning of one prelude function. `ret` is the scalar result type. The second
component lists notes for behaviour the prelude leaves to C++ UB. -/
def scalar (name : String) (ret : Ty) (args : List Val) : Res (Val × List String) := do
  let ok (v : Val) : Res (Val × List String) := pure (v, [])
  match name, args with
  | "max", [.int w s x, .int _ _ y] =>
    let y : BitVec w := BitVec.ofNat w y.toNat
    ok (.int w s (if intValue s x < intValue s y then y else x))
  | "min", [.int w s x, .int _ _ y] =>
    let y : BitVec w := BitVec.ofNat w y.toNat
    ok (.int w s (if intValue s x < intValue s y then x else y))
  | "max", [.f32 x, .f32 y] => ok (.f32 (f32max x y))
  | "min", [.f32 x, .f32 y] => ok (.f32 (f32min x y))
  | "max", [a, b] => ok (← fl2 (fun x y => f32max x y) fmaxC a b)
  | "min", [a, b] => ok (← fl2 (fun x y => f32min x y) fminC a b)
  | "abs", [.int w true x] =>
    pure (.int w true (if x.slt 0 then -x else x),
      if x == BitVec.intMin w ∧ w > 0 then ["abs of the most negative integer (C++ UB in I32_abs)"] else [])
  | "abs", [.int w false x] => ok (.int w false x)
  | "abs", [a] => ok (← fl1 Float32.abs Float.abs a)
  | "sign", [a] =>
    let r? : Option Int := match a with
      | .int _ s x => some (let i := intValue s x; if i == 0 then 0 else if i < 0 then -1 else 1)
      | _ => (asDouble a).map fun d => if d == 0 then 0 else if d < 0 then -1 else 1
    match r?, ret with
    | some r, .int rw rs => ok (.int rw rs (BitVec.ofInt rw r))
    | some r, .float 32 => ok (.f32 (Float32.ofInt r))
    | some r, .float 64 => ok (.f64 (Float.ofInt r))
    | some r, _ => ok (.int 32 true (BitVec.ofInt 32 r))
    | none, _ => throw (.malformed "sign operand")
  | "sqrt", [a] => ok (← fl1 Float32.sqrt Float.sqrt a)
  | "rsqrt", [a] => ok (← fl1 (fun x => 1 / x.sqrt) (fun x => 1 / x.sqrt) a)
  | "exp", [a] => ok (← fl1 Float32.exp Float.exp a)
  | "exp2", [a] => ok (← fl1 Float32.exp2 Float.exp2 a)
  | "log", [a] => ok (← fl1 Float32.log Float.log a)
  | "log2", [a] => ok (← fl1 Float32.log2 Float.log2 a)
  | "log10", [a] => ok (← fl1 Float32.log10 Float.log10 a)
  | "sin", [a] => ok (← fl1 Float32.sin Float.sin a)
  | "cos", [a] => ok (← fl1 Float32.cos Float.cos a)
  | "tan", [a] => ok (← fl1 Float32.tan Float.tan a)
  | "asin", [a] => ok (← fl1 Float32.asin Float.asin a)
  | "acos", [a] => ok (← fl1 Float32.acos Float.acos a)
  | "atan", [a] => ok (← fl1 Float32.atan Float.atan a)
  | "sinh", [a] => ok (← fl1 Float32.sinh Float.sinh a)
  | "cosh", [a] => ok (← fl1 Float32.cosh Float.cosh a)
  | "tanh", [a] => ok (← fl1 Float32.tanh Float.tanh a)
  | "asinh", [a] => ok (← fl1 Float32.asinh Float.asinh a)
  | "acosh", [a] => ok (← fl1 Float32.acosh Float.acosh a)
  | "atanh", [a] => ok (← fl1 Float32.atanh Float.atanh a)
  | "floor", [a] => ok (← fl1 Float32.floor Float.floor a)
  | "ceil", [a] => ok (← fl1 Float32.ceil Float.ceil a)
  | "round", [a] => ok (← fl1 Float32.round Float.round a)
  | "trunc", [a] => ok (← fl1 (fun x => if x < 0 then x.ceil else x.floor) truncF a)
  | "frac", [a] => ok (← fl1 (fun x => x - x.floor) (fun x => x - x.floor) a)
  -- F32_atan2 computes in double and rounds (prelude :265-268).
  | "atan2", [.f32 x, .f32 y] => ok (.f32 (Float.atan2 x.toFloat y.toFloat).toFloat32)
  | "atan2", [a, b] => ok (← fl2 Float32.atan2 Float.atan2 a b)
  | "pow", [a, b] => ok (← fl2 Float32.pow Float.pow a b)
  | "fmod", [.f32 x, .f32 y] => ok (.f32 (FloatBits.fmod x.toFloat y.toFloat).toFloat32)
  | "fmod", [a, b] => ok (← fl2 (fun x y => (FloatBits.fmod x.toFloat y.toFloat).toFloat32) FloatBits.fmod a b)
  -- fmaf: the product of two binary32 values is exact in binary64, so only the final sum is
  -- rounded twice (binary64, then binary32); recorded as a note when that could matter.
  | "fma", [.f32 a, .f32 b, .f32 c] =>
    pure (.f32 (a.toFloat * b.toFloat + c.toFloat).toFloat32, [])
  | "fma", [.f64 a, .f64 b, .f64 c] => pure (.f64 (a * b + c), ["fma on double computed as a*b+c (two roundings)"])
  | "isnan", [a] => match asDouble a with
    | some d => ok (.bool d.isNaN) | none => throw (.malformed "isnan operand")
  | "isinf", [a] => match asDouble a with
    | some d => ok (.bool d.isInf) | none => throw (.malformed "isinf operand")
  | "isfinite", [a] => match asDouble a with
    | some d => ok (.bool d.isFinite) | none => throw (.malformed "isfinite operand")
  | "asuint", [.f32 x] => ok (.int 32 false (BitVec.ofNat 32 x.toBits.toNat))
  | "asint", [.f32 x] => ok (.int 32 true (BitVec.ofNat 32 x.toBits.toNat))
  | "asuint", [.int w _ x] => ok (.int w false x)
  | "asint", [.int w _ x] => ok (.int w true x)
  | "asfloat", [.int _ _ x] => ok (.f32 (Float32.ofBits x.toNat.toUInt32))
  | "asfloat", [.f32 x] => ok (.f32 x)
  | "asdouble", [.int _ _ lo, .int _ _ hi] =>
    ok (.f64 (Float.ofBits (hi.toNat * 2 ^ 32 + lo.toNat).toUInt64))
  | "bool", [v] => match v with
    | .int _ _ x => ok (.bool (x != 0))
    | .bool b => ok (.bool b)
    | _ => match asDouble v with
      | some d => ok (.bool (d != 0)) | none => throw (.malformed "bool() operand")
  | "f32tof16", [.f32 x] => ok (.int 32 false (BitVec.ofNat 32 (preludeF32ToF16 x.toBits.toNat)))
  | "f16tof32", [.int _ _ x] => ok (.f32 (FloatBits.doubleOfHalf (BitVec.ofNat 16 x.toNat)).toFloat32)
  | "countbits", [.int w _ x] => ok (.int 32 false (BitVec.ofNat 32 (popcount w x.toNat)))
  | "firstbitlow", [.int w _ x] =>
    ok (.int 32 false (match lowBit? w x.toNat with | some i => BitVec.ofNat 32 i | none => BitVec.allOnes 32))
  | "firstbithigh", [.int w s x] =>
    let v := if s ∧ x.slt 0 then ~~~x else x
    ok (.int 32 false (match highBit? w v.toNat with | some i => BitVec.ofNat 32 i | none => BitVec.allOnes 32))
  | "reversebits", [.int w s x] => ok (.int w s (BitVec.ofNat w (reverseBits w x.toNat)))
  | n, _ => throw (.unsupported s!"GenericAsm prelude function {n}/{args.length}")

/-- Apply `name` to `args`, element by element when some argument is a vector. -/
def apply (name : String) (ret : Ty) (args : List Val) : Res (Val × List String) := do
  let len? := args.findSome? fun v => match v with | .arr xs => some xs.length | _ => none
  match len? with
  | none => scalar name ret args
  | some n =>
    let mut outs : Array Val := #[]
    let mut notes : List String := []
    for i in [0:n] do
      let ai ← args.mapM fun v => match v with
        | .arr xs => match xs[i]? with
          | some x => pure x
          | none => throw (.malformed "vector intrinsic arguments of different lengths")
        | x => pure x
      let (r, ns) ← scalar name (elemTy ret) ai
      outs := outs.push r
      notes := notes ++ ns
    return (.arr outs.toList, notes)

end Slang.IR.Intrinsics

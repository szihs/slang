import Slang.Matrix.Model

/-!
# An evaluator for small vector and matrix programs

`tools/matrix_diff.py` writes each generated Slang program a second time in
the small S-expression language below; `matrix-oracle` evaluates it with this
file and prints the numbers every runner must print.  The vector and matrix
operations are the typed ones of `Slang.Matrix.Model`: a dynamic value is
turned into a `Mat Int r c` or `Vec Int n`, the model operation is applied,
and the result is flattened row by row.

Values: an element type (`f` float, `i` int, `u` uint, `b` bool), a shape
(`s`, `(v N)`, `(m R C)`) and the elements in row-major order as `Int`s.
`float` values are kept as exact integers; a result outside ±2^24, or a
division that is not exact, makes the program unusable (`ub`), as do a signed
32-bit overflow, a division by zero, and `%` with a negative operand (route
around F41).  `uint` wraps modulo 2^32.

Statements, one per line:
  (let NAME TY SHAPE EXPR)   (set PLACE EXPR)   (op OP PLACE EXPR)   (print EXPR)
Places: NAME | (row P I) | (idx P I) | (swz P I...) | (mswz P R C R C ...)
Expressions: NAME | (lit TY SHAPE X...) | (ctor TY SHAPE E...) | (cast TY SHAPE E)
  | (conv TY E) | (row E I) | (idx E I) | (swz E I...) | (mswz E R C ...)
  | (bin OP A B) with OP in add sub mul div mod | (cmp OP A B) with OP in lt le gt ge eq ne
  | (neg E) | (not E) | (mul A B) | (transpose E) | (det E) | (dot A B) | (any E) | (all E)
  | (id E)
-/

namespace Slang.Matrix.Eval
open Slang.Matrix

inductive Elem | f | i | u | b
  deriving BEq, Repr, Inhabited

inductive Shape | s | v (n : Nat) | m (r c : Nat)
  deriving BEq, Repr, Inhabited

def Shape.size : Shape → Nat
  | .s => 1 | .v n => n | .m r c => r * c

structure Val where
  ty : Elem
  sh : Shape
  d : Array Int
  deriving Repr, Inhabited

/-- `ub` marks a program the harness must discard; `err` is a malformed program. -/
abbrev M := Except String

def ub {α} (msg : String) : M α := throw ("ub " ++ msg)
def bad {α} (msg : String) : M α := throw ("err " ++ msg)

def two31 : Int := 2147483648
def two32 : Int := 4294967296
def two24 : Int := 16777216

/-- Bring an exact result into the element type. -/
def norm : Elem → Int → M Int
  | .f, x => if x.natAbs ≥ two24.toNat then ub "float result not exact" else pure x
  | .i, x => if x < -two31 ∨ x ≥ two31 then ub "signed overflow" else pure x
  | .u, x => pure (x % two32)
  | .b, x => pure (if x == 0 then 0 else 1)

/-- Element conversion `To(from)`. -/
def convElem (to fr : Elem) (x : Int) : M Int :=
  match to, fr with
  | .b, _ => pure (if x == 0 then 0 else 1)
  | .u, .f => if x < 0 then ub "negative float to uint" else norm .u x
  | .i, .u => pure (if x ≥ two31 then x - two32 else x)
  | t, _ => norm t x

def mapM' (f : Int → M Int) (a : Array Int) : M (Array Int) := a.mapM f

/-- Typed views of a dynamic value. -/
def toMat (r c : Nat) (a : Array Int) : Mat Int r c := fun i j => a.getD (i.val * c + j.val) 0
def toVec (n : Nat) (a : Array Int) : Vec Int n := fun i => a.getD i.val 0
def ofMat {r c} (m : Mat Int r c) : Array Int := (Mat.flatRow m).toArray
def ofVec {n} (v : Vec Int n) : Array Int := ((List.finRange n).map v).toArray

def finOf (n i : Nat) : M (Fin n) :=
  if h : i < n then pure ⟨i, h⟩ else bad s!"index {i} out of range {n}"

/-- Element-wise binary operator with scalar broadcast (spec
`expressions-operators.md:368-372`). -/
def zipB (f : Int → Int → M Int) (a b : Val) : M (Shape × Array Int) := do
  if a.sh == b.sh then
    let mut out := #[]
    for k in [0:a.d.size] do out := out.push (← f a.d[k]! b.d[k]!)
    pure (a.sh, out)
  else if a.sh == .s then
    pure (b.sh, ← b.d.mapM (fun y => f a.d[0]! y))
  else if b.sh == .s then
    pure (a.sh, ← a.d.mapM (fun x => f x b.d[0]!))
  else bad "shape mismatch in element-wise operator"

def arith (op : String) (t : Elem) (x y : Int) : M Int := do
  match op with
  | "add" => norm t (x + y)
  | "sub" => norm t (x - y)
  | "mul" => norm t (x * y)
  | "div" =>
    if y == 0 then ub "division by zero" else
    match t with
    | .f => if x % y != 0 then ub "inexact float division" else norm t (x.tdiv y)
    | _ => norm t (x.tdiv y)
  | "mod" =>
    if y == 0 then ub "remainder by zero" else
    match t with
    | .f => ub "float remainder not generated"
    | .i => if x < 0 ∨ y < 0 then ub "negative remainder operand" else norm t (x.tmod y)
    | _ => norm t (x.tmod y)
  | _ => bad s!"unknown operator {op}"

def cmpOp (op : String) (x y : Int) : M Int :=
  let r := match op with
    | "lt" => some (decide (x < y)) | "le" => some (decide (x ≤ y))
    | "gt" => some (decide (x > y)) | "ge" => some (decide (x ≥ y))
    | "eq" => some (x == y) | "ne" => some (x != y) | _ => none
  match r with
  | some true => pure 1 | some false => pure 0 | none => bad s!"unknown comparison {op}"

/-- `determinant` through the model's `det2`, `det3`, `det4`. -/
def detOf (v : Val) : M Int :=
  match v.sh with
  | .m 1 1 => pure v.d[0]!
  | .m 2 2 => pure (Mat.det2 (toMat 2 2 v.d))
  | .m 3 3 => pure (Mat.det3 (toMat 3 3 v.d))
  | .m 4 4 => pure (Mat.det4 (toMat 4 4 v.d))
  | _ => bad "determinant of a non-square matrix"

/-- Convert `v` to element type `t` and shape `sh` the way an initialisation
`T x = v;` does: same shape, or a scalar splat. -/
def coerce (t : Elem) (sh : Shape) (v : Val) : M Val := do
  let d ← v.d.mapM (convElem t v.ty)
  if v.sh == sh then pure ⟨t, sh, d⟩
  else if v.sh == .s then pure ⟨t, sh, Array.replicate sh.size d[0]!⟩
  else bad "shape mismatch in assignment"

/-- The cast `(T)v`: splat, element conversion, `matrix<T,2,2>` ↔ `vector<T,4>`
(`expressions-conversions.md:168`), or truncation to a smaller matrix
(`Mat.truncate`). -/
def castTo (t : Elem) (sh : Shape) (v : Val) : M Val := do
  let d ← v.d.mapM (convElem t v.ty)
  match v.sh, sh with
  | .s, _ => pure ⟨t, sh, Array.replicate sh.size d[0]!⟩
  | .m 2 2, .v 4 => pure ⟨t, sh, ofVec (Mat.toVec4 (toMat 2 2 d))⟩
  | .v 4, .m 2 2 => pure ⟨t, sh, ofMat (Mat.ofVec4 (toVec 4 d))⟩
  | .m r c, .m r' c' =>
    if h : r' ≤ r ∧ c' ≤ c then pure ⟨t, sh, ofMat (Mat.truncate r' c' h.1 h.2 (toMat r c d))⟩
    else bad "matrix cast to a larger shape"
  | a, b => if a == b then pure ⟨t, sh, d⟩ else bad "unsupported cast"

/-- A constructor call `T(args...)`: one scalar is a splat; otherwise the
arguments' elements are concatenated in row-major order (spec
`types-vector-and-matrix.md:134-138`, `expressions-conversions.md:158-171`). -/
def ctor (t : Elem) (sh : Shape) (args : List Val) : M Val := do
  match args with
  | [a] => if a.sh == .s then castTo t sh a else
           if a.sh.size == sh.size then
             (match a.sh, sh with
              | .m _ _, .m _ _ => if a.sh == sh then coerce t sh a else castTo t sh a
              | _, _ => do pure ⟨t, sh, ← a.d.mapM (convElem t a.ty)⟩)
           else castTo t sh a
  | _ =>
    let mut d := #[]
    for a in args do
      for x in a.d do d := d.push (← convElem t a.ty x)
    if d.size != sh.size then bad s!"constructor needs {sh.size} elements, got {d.size}"
    else pure ⟨t, sh, d⟩

def mulOf (a b : Val) : M Val := do
  if a.ty != b.ty then bad "mul of different element types" else
  let t := a.ty
  let (sh, d) ← match a.sh, b.sh with
    | .m r k, .m k' c => if k == k' then pure (Shape.m r c, ofMat (Mat.mul (toMat r k a.d) (toMat k c b.d)))
                         else bad "mul shapes"
    | .m r k, .v k' => if k == k' then pure (Shape.v r, ofVec (Mat.mulMV (toMat r k a.d) (toVec k b.d)))
                       else bad "mul shapes"
    | .v k, .m k' c => if k == k' then pure (Shape.v c, ofVec (Mat.mulVM (toVec k a.d) (toMat k c b.d)))
                       else bad "mul shapes"
    | _, _ => bad "mul form not modelled"
  pure ⟨t, sh, ← d.mapM (norm t)⟩

inductive SX | atom (s : String) | list (l : List SX)
  deriving Repr, Inhabited

partial def tokenize (s : String) : List String :=
  let s := s.replace "(" " ( " |>.replace ")" " ) "
  (s.splitOn " ").filter (· ≠ "") |>.filter (· ≠ "\t")

partial def parseSX : List String → M (SX × List String)
  | "(" :: rest => do
    let mut acc := #[]
    let mut r := rest
    repeat
      match r with
      | ")" :: r' => return (.list acc.toList, r')
      | [] => bad "unbalanced parentheses"
      | _ =>
        let (x, r') ← parseSX r
        acc := acc.push x
        r := r'
    bad "unreachable"
  | ")" :: _ => bad "unexpected )"
  | a :: rest => pure (.atom a, rest)
  | [] => bad "empty expression"

def parseLine (s : String) : M SX := do
  let (x, rest) ← parseSX (tokenize s)
  if rest.isEmpty then pure x else bad "trailing tokens"

def atomNat : SX → M Nat
  | .atom a => match a.toNat? with | some n => pure n | none => bad s!"not a number: {a}"
  | _ => bad "expected a number"

def atomInt : SX → M Int
  | .atom a => match a.toInt? with | some n => pure n | none => bad s!"not a number: {a}"
  | _ => bad "expected a number"

def parseElem : SX → M Elem
  | .atom "f" => pure .f | .atom "i" => pure .i | .atom "u" => pure .u | .atom "b" => pure .b
  | _ => bad "element type"

def parseShape : SX → M Shape
  | .atom "s" => pure .s
  | .list [.atom "v", n] => do pure (.v (← atomNat n))
  | .list [.atom "m", r, c] => do pure (.m (← atomNat r) (← atomNat c))
  | _ => bad "shape"

abbrev Env := List (String × Val)

def lookup (env : Env) (n : String) : M Val :=
  match env.lookup n with | some v => pure v | none => bad s!"unknown variable {n}"

def rowOf (v : Val) (i : Nat) : M Val :=
  match v.sh with
  | .m r c => do let i ← finOf r i; pure ⟨v.ty, .v c, ofVec (Mat.row (toMat r c v.d) i)⟩
  | _ => bad "row of a non-matrix"

def idxOf (v : Val) (i : Nat) : M Val :=
  match v.sh with
  | .v n => do let i ← finOf n i; pure ⟨v.ty, .s, #[toVec n v.d i]⟩
  | _ => bad "index of a non-vector"

def compN (v : Val) : M Nat :=
  match v.sh with | .v n => pure n | .s => pure 1 | _ => bad "swizzle of a matrix"

def swzOf (v : Val) (ids : List Nat) : M Val := do
  let n ← compN v
  let k := ids.length
  let idx ← ids.mapM (finOf n)
  if h : 0 < n then
    let f : Fin k → Fin n := fun t => idx.getD t.val ⟨0, h⟩
    let r := Vec.swizzle (toVec n v.d) f
    pure ⟨v.ty, if k == 1 then .s else .v k, ofVec r⟩
  else bad "swizzle of an empty vector"

/-- A swizzle write through `Vec.swizzleSet`; repeated components are refused
(spec `types-vector-and-matrix.md:30`). -/
def swzSet (v : Val) (ids : List Nat) (w : Val) : M Val := do
  let n ← compN v
  let k := ids.length
  if ids.eraseDups.length != k then bad "repeated component in a swizzle write" else
  let idx ← ids.mapM (finOf n)
  let w ← coerce v.ty (if k == 1 then .s else .v k) w
  if h : 0 < n then
    let f : Fin k → Fin n := fun t => idx.getD t.val ⟨0, h⟩
    pure ⟨v.ty, v.sh, ofVec (Vec.swizzleSet (toVec n v.d) f (toVec k w.d))⟩
  else bad "swizzle of an empty vector"

def pairs : List Nat → M (List (Nat × Nat))
  | [] => pure []
  | a :: b :: r => do pure ((a, b) :: (← pairs r))
  | _ => bad "odd matrix swizzle"

/-- HLSL matrix swizzle read `m._m01_m10` (zero-based pairs). -/
def mswzOf (v : Val) (ps : List (Nat × Nat)) : M Val :=
  match v.sh with
  | .m r c => do
    let xs ← ps.mapM (fun (i, j) => do
      let i ← finOf r i; let j ← finOf c j; pure (toMat r c v.d i j))
    pure ⟨v.ty, if xs.length == 1 then .s else .v xs.length, xs.toArray⟩
  | _ => bad "matrix swizzle of a non-matrix"

def mswzSet (v : Val) (ps : List (Nat × Nat)) (w : Val) : M Val :=
  match v.sh with
  | .m r c => do
    if ps.eraseDups.length != ps.length then bad "repeated element in a matrix swizzle write" else
    let w ← coerce v.ty (if ps.length == 1 then .s else .v ps.length) w
    let mut m := toMat r c v.d
    let mut k := 0
    for (i, j) in ps do
      let i ← finOf r i; let j ← finOf c j
      m := Mat.setElem m i j w.d[k]!
      k := k + 1
    pure ⟨v.ty, v.sh, ofMat m⟩
  | _ => bad "matrix swizzle of a non-matrix"

def setRowV (v : Val) (i : Nat) (w : Val) : M Val :=
  match v.sh with
  | .m r c => do
    let i ← finOf r i
    let w ← coerce v.ty (.v c) w
    pure ⟨v.ty, v.sh, ofMat (Mat.setRow (toMat r c v.d) i (toVec c w.d))⟩
  | _ => bad "row write to a non-matrix"

def setIdxV (v : Val) (i : Nat) (w : Val) : M Val :=
  match v.sh with
  | .v n => do
    let i ← finOf n i
    let w ← coerce v.ty .s w
    pure ⟨v.ty, v.sh, ofVec (Vec.set (toVec n v.d) i w.d[0]!)⟩
  | _ => bad "index write to a non-vector"

def boolRed (all : Bool) (v : Val) : Val :=
  let nz := v.d.toList.map (· != 0)
  let r := if all then nz.all id else nz.any id
  ⟨.b, .s, #[if r then 1 else 0]⟩

partial def eval (env : Env) : SX → M Val
  | .atom n => lookup env n
  | .list (.atom "lit" :: t :: sh :: xs) => do
    let t ← parseElem t; let sh ← parseShape sh
    let d ← xs.toArray.mapM (fun x => do norm t (← atomInt x))
    if d.size != sh.size then bad "literal size" else pure ⟨t, sh, d⟩
  | .list (.atom "ctor" :: t :: sh :: args) => do
    ctor (← parseElem t) (← parseShape sh) (← args.mapM (eval env))
  | .list [.atom "cast", t, sh, e] => do castTo (← parseElem t) (← parseShape sh) (← eval env e)
  | .list [.atom "conv", t, e] => do
    let v ← eval env e; let t ← parseElem t
    pure ⟨t, v.sh, ← v.d.mapM (convElem t v.ty)⟩
  | .list [.atom "id", e] => eval env e
  | .list [.atom "row", e, i] => do rowOf (← eval env e) (← atomNat i)
  | .list [.atom "idx", e, i] => do idxOf (← eval env e) (← atomNat i)
  | .list (.atom "swz" :: e :: ids) => do swzOf (← eval env e) (← ids.mapM atomNat)
  | .list (.atom "mswz" :: e :: ids) => do mswzOf (← eval env e) (← pairs (← ids.mapM atomNat))
  | .list [.atom "bin", .atom op, a, b] => do
    let a ← eval env a; let b ← eval env b
    if a.ty != b.ty then bad "operand types differ" else
    let (sh, d) ← zipB (arith op a.ty) a b
    pure ⟨a.ty, sh, d⟩
  | .list [.atom "cmp", .atom op, a, b] => do
    let a ← eval env a; let b ← eval env b
    if a.ty != b.ty then bad "operand types differ" else
    let (sh, d) ← zipB (cmpOp op) a b
    pure ⟨.b, sh, d⟩
  | .list [.atom "neg", e] => do
    let v ← eval env e
    if v.ty == .b then bad "negation of bool" else
    pure ⟨v.ty, v.sh, ← v.d.mapM (fun x => norm v.ty (-x))⟩
  | .list [.atom "not", e] => do
    let v ← eval env e
    pure ⟨.b, v.sh, v.d.map (fun x => if x == 0 then 1 else 0)⟩
  | .list [.atom "mul", a, b] => do mulOf (← eval env a) (← eval env b)
  | .list [.atom "transpose", e] => do
    let v ← eval env e
    match v.sh with
    | .m r c => pure ⟨v.ty, .m c r, ofMat (Mat.transpose (toMat r c v.d))⟩
    | _ => bad "transpose of a non-matrix"
  | .list [.atom "det", e] => do
    let v ← eval env e
    pure ⟨v.ty, .s, #[← norm v.ty (← detOf v)]⟩
  | .list [.atom "dot", a, b] => do
    let a ← eval env a; let b ← eval env b
    match a.sh, b.sh with
    | .v n, .v n' => if n == n' && a.ty == b.ty then
        pure ⟨a.ty, .s, #[← norm a.ty (Vec.dot (toVec n a.d) (toVec n b.d))]⟩ else bad "dot shapes"
    | _, _ => bad "dot of non-vectors"
  | .list [.atom "any", e] => do pure (boolRed false (← eval env e))
  | .list [.atom "all", e] => do pure (boolRed true (← eval env e))
  | x => bad s!"unknown expression {repr x}"

/-- Write `w` through a place, rebuilding each enclosing value. -/
partial def assign (env : Env) (p : SX) (w : Val) : M Env :=
  match p with
  | .atom n => do
    let old ← lookup env n
    let nv ← coerce old.ty old.sh w
    pure ((n, nv) :: env.filter (·.1 != n))
  | .list [.atom "row", q, i] => do
    let old ← eval env q
    assign env q (← setRowV old (← atomNat i) w)
  | .list [.atom "idx", q, i] => do
    let old ← eval env q
    assign env q (← setIdxV old (← atomNat i) w)
  | .list (.atom "swz" :: q :: ids) => do
    let old ← eval env q
    assign env q (← swzSet old (← ids.mapM atomNat) w)
  | .list (.atom "mswz" :: q :: ids) => do
    let old ← eval env q
    assign env q (← mswzSet old (← pairs (← ids.mapM atomNat)) w)
  | _ => bad "not a place"

/-- The printed form of one element: `uint` as its signed 32-bit reading,
`bool` as 0/1, `float` as its (exact integer) value. -/
def shown (t : Elem) (x : Int) : Int :=
  match t with
  | .u => if x ≥ two31 then x - two32 else x
  | _ => x

def step (env : Env) (out : Array Int) (line : SX) : M (Env × Array Int) := do
  match line with
  | .list [.atom "let", .atom n, t, sh, e] => do
    let v ← coerce (← parseElem t) (← parseShape sh) (← eval env e)
    pure ((n, v) :: env.filter (·.1 != n), out)
  | .list [.atom "set", p, e] => do pure (← assign env p (← eval env e), out)
  | .list [.atom "op", .atom op, p, e] => do
    let old ← eval env p
    let r ← eval env e
    let r ← if r.ty != old.ty then coerce old.ty r.sh r else pure r
    let (sh, d) ← zipB (arith op old.ty) old r
    pure (← assign env p ⟨old.ty, sh, d⟩, out)
  | .list [.atom "print", e] => do
    let v ← eval env e
    pure (env, out ++ v.d.map (shown v.ty))
  | _ => bad "unknown statement"

/-- Run a program (one statement per line); the printed numbers in order. -/
def run (lines : List String) : M (Array Int) := do
  let mut env : Env := []
  let mut out := #[]
  for l in lines do
    if l.trimAscii.toString.isEmpty then continue
    let (e, o) ← step env out (← parseLine l.trimAscii.toString)
    env := e; out := o
  pure out

end Slang.Matrix.Eval

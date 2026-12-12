import Slang.DiffRules.Model
/-
diffrules-oracle: exact values of the derivative rules of `Slang/DiffRules/Model.lean`.

Reads queries from stdin, one per line:

    ID FN SHAPE | x0 x1 ... | dx0 dx1 ... | u0 u1 ...

`x` are the primal inputs, all arguments flattened one after the other (vectors by component,
matrices row by row); `dx` the input tangents in the same layout; `u` the output adjoint
(`dOut`), flattened. Numbers are integers or fractions `p/q`.

Prints one line per query:

    ID P <primal> F <forward rule> B <backward rule> M <derivative of the definition>

`F` is the source's forward rule applied to (`x`, `dx`); `B` the source's backward rule applied
to (`x`, `u`), one adjoint per input in the input layout; `M` is the ε-part of the definition
evaluated at dual numbers (the formal derivative, valid away from kinks). For the built-ins whose
derivative the compiler generates from a Slang body (`determinant`, `reflect`, `dst`,
`smoothstep`, `step`, the operators) `F` and `M` are both that dual evaluation and `B` is its
transpose (computed column by column). Unknown functions print `ID ERR ...`.

SHAPE: `s`, `vN`, `mRxC` for the element-wise built-ins; `vN` for dot/reflect/lensq; `v3` for
cross; `N,M` for mulvm (vector<N> × matrix<N,M>) and mulmv (matrix<N,M> × vector<M>);
`R,N,C` for mulmm; `R,C` for transpose; `N` for det.
-/
open Slang.DiffRules

def parseRat (s : String) : Option Rat :=
  match s.splitOn "/" with
  | [a] => (a.toInt?).map (fun i => (i : Rat))
  | [a, b] => do
    let x ← a.toInt?
    let y ← b.toInt?
    if y = 0 then none else some ((x : Rat) / (y : Rat))
  | _ => none

def showRat (q : Rat) : String :=
  if q.den = 1 then toString q.num else s!"{q.num}/{q.den}"

def toFn (l : List Rat) : Nat → Rat := fun i => l.getD i 0

def toFnD (l : List Dual) : Nat → Dual := fun i => l.getD i ⟨0, 0⟩

/-- Element-wise built-ins: number of arguments, primal, forward rule, backward rule, and the
generic definition. -/
structure EW where
  arity : Nat
  primal : List Rat → Rat
  fwd : List Rat → List Rat → Rat
  bwd : List Rat → Rat → List Rat
  dual : List Dual → Dual

def g (l : List Rat) (i : Nat) : Rat := l.getD i 0
def gd (l : List Dual) (i : Nat) : Dual := l.getD i ⟨0, 0⟩

def ewTable (fn : String) : Option EW :=
  match fn with
  | "abs" => some ⟨1, fun x => fAbs (g x 0), fun x d => absFwd (g x 0) (g d 0),
      fun x u => [absBwd (g x 0) u], fun x => fAbs (gd x 0)⟩
  | "saturate" => some ⟨1, fun x => fSat (g x 0), fun x d => satFwd (g x 0) (g d 0),
      fun x u => [satBwd (g x 0) u], fun x => fSat (gd x 0)⟩
  | "frac" => some ⟨1, fun x => fFrac (g x 0), fun x d => fracFwd (g x 0) (g d 0),
      fun x u => [fracBwd (g x 0) u], fun x => fFrac (gd x 0)⟩
  | "neg" => some ⟨1, fun x => -(g x 0), fun _ d => -(g d 0), fun _ u => [-u],
      fun x => Num.neg (gd x 0)⟩
  | "max" => some ⟨2, fun x => fMax (g x 0) (g x 1), fun x d => maxFwd (g x 0) (g x 1) (g d 0) (g d 1),
      fun x u => let r := maxBwd (g x 0) (g x 1) u; [r.1, r.2], fun x => fMax (gd x 0) (gd x 1)⟩
  | "min" => some ⟨2, fun x => fMin (g x 0) (g x 1), fun x d => minFwd (g x 0) (g x 1) (g d 0) (g d 1),
      fun x u => let r := minBwd (g x 0) (g x 1) u; [r.1, r.2], fun x => fMin (gd x 0) (gd x 1)⟩
  | "fmod" => some ⟨2, fun x => fFmod (g x 0) (g x 1), fun x d => fmodFwd (g x 0) (g x 1) (g d 0) (g d 1),
      fun x u => let r := fmodBwd (g x 0) (g x 1) u; [r.1, r.2], fun x => fFmod (gd x 0) (gd x 1)⟩
  | "copysign" => some ⟨2, fun x => fCopysign (g x 0) (g x 1),
      fun x d => copysignFwd (g x 0) (g x 1) (g d 0) (g d 1),
      fun x u => let r := copysignBwd (g x 0) (g x 1) u; [r.1, r.2],
      fun x => fCopysign (gd x 0) (gd x 1)⟩
  | "step" => some ⟨2, fun x => fStep (g x 0) (g x 1), fun _ _ => 0, fun _ _ => [0, 0],
      fun x => fStep (gd x 0) (gd x 1)⟩
  | "add" => some ⟨2, fun x => g x 0 + g x 1, fun _ d => g d 0 + g d 1, fun _ u => [u, u],
      fun x => Num.add (gd x 0) (gd x 1)⟩
  | "sub" => some ⟨2, fun x => g x 0 - g x 1, fun _ d => g d 0 - g d 1, fun _ u => [u, -u],
      fun x => Num.sub (gd x 0) (gd x 1)⟩
  | "mul" => some ⟨2, fun x => g x 0 * g x 1, fun x d => g d 0 * g x 1 + g d 1 * g x 0,
      fun x u => [u * g x 1, u * g x 0], fun x => Num.mul (gd x 0) (gd x 1)⟩
  | "div" => some ⟨2, fun x => g x 0 / g x 1,
      fun x d => (g d 0 * g x 1 - g x 0 * g d 1) / (g x 1 * g x 1),
      fun x u => [u / g x 1, -(u * g x 0) / (g x 1 * g x 1)], fun x => Num.div (gd x 0) (gd x 1)⟩
  | "clamp" => some ⟨3, fun x => fClamp (g x 0) (g x 1) (g x 2),
      fun x d => clampFwd (g x 0) (g x 1) (g x 2) (g d 0) (g d 1) (g d 2),
      fun x u => let r := clampBwd (g x 0) (g x 1) (g x 2) u; [r.1, r.2.1, r.2.2],
      fun x => fClamp (gd x 0) (gd x 1) (gd x 2)⟩
  | "lerp" => some ⟨3, fun x => fLerp (g x 0) (g x 1) (g x 2),
      fun x d => lerpFwd (g x 0) (g x 1) (g x 2) (g d 0) (g d 1) (g d 2),
      fun x u => let r := lerpBwd (g x 0) (g x 1) (g x 2) u; [r.1, r.2.1, r.2.2],
      fun x => fLerp (gd x 0) (gd x 1) (gd x 2)⟩
  | "mad" | "fma" => some ⟨3, fun x => fMad (g x 0) (g x 1) (g x 2),
      fun x d => madFwd (g x 0) (g x 1) (g x 2) (g d 0) (g d 1) (g d 2),
      fun x u => let r := madBwd (g x 0) (g x 1) (g x 2) u; [r.1, r.2.1, r.2.2],
      fun x => fMad (gd x 0) (gd x 1) (gd x 2)⟩
  | "smoothstep" => some ⟨3, fun x => fSmooth (g x 0) (g x 1) (g x 2),
      fun x d => (fSmooth (⟨g x 0, g d 0⟩ : Dual) ⟨g x 1, g d 1⟩ ⟨g x 2, g d 2⟩).d,
      fun x u => (List.range 3).map (fun k =>
        u * (fSmooth (⟨g x 0, if k = 0 then 1 else 0⟩ : Dual) ⟨g x 1, if k = 1 then 1 else 0⟩
          ⟨g x 2, if k = 2 then 1 else 0⟩).d),
      fun x => fSmooth (gd x 0) (gd x 1) (gd x 2)⟩
  | _ => none

/-- Number of elements of an element-wise shape. -/
def shapeCount (shape : String) : Option Nat :=
  if shape = "s" then some 1
  else if shape.startsWith "v" then (shape.drop 1).toString.toNat?
  else if shape.startsWith "m" then
    match ((shape.drop 1).toString).splitOn "x" with
    | [a, b] => do let r ← a.toNat?; let c ← b.toNat?; pure (r * c)
    | _ => none
  else none

/-- Flattened result of a whole-vector built-in: primal, forward rule, backward rule, dual. -/
structure Res where
  p : List Rat
  f : List Rat
  b : List Rat
  m : List Rat

/-- Dual evaluation of a vector function `h` (inputs flattened, `nin` of them, `nout` outputs). -/
def dualCols (h : List Dual → List Dual) (x : List Rat) (dir : List Rat) : List Rat :=
  (h ((List.range x.length).map (fun i => (⟨g x i, g dir i⟩ : Dual)))).map (·.d)

/-- Transpose of the dual evaluation: adjoint `u` mapped back to the inputs, column by column. -/
def dualBwd (h : List Dual → List Dual) (x : List Rat) (u : List Rat) : List Rat :=
  (List.range x.length).map fun i =>
    let col := dualCols h x ((List.range x.length).map (fun k => if k = i then 1 else 0))
    ((List.range col.length).map (fun k => g u k * g col k)).foldl (· + ·) 0

def byDual (h : List Dual → List Dual) (x d u : List Rat) : Res :=
  let pr := (h (x.map (fun v => (⟨v, 0⟩ : Dual)))).map (·.p)
  let fw := dualCols h x d
  ⟨pr, fw, dualBwd h x u, fw⟩

def parseDims (s : String) : List Nat := (s.splitOn ",").filterMap String.toNat?

def wholeVec (fn shape : String) (x d u : List Rat) : Option Res :=
  match fn with
  | "dot" | "lensq" =>
    let n := (shapeCount shape).getD 0
    let (xa, xb, da, db) :=
      if fn = "dot" then (x.take n, x.drop n, d.take n, d.drop n) else (x, x, d, d)
    let pr := fDot n (toFn xa) (toFn xb)
    let fw := dotFwd n (toFn xa) (toFn xb) (toFn da) (toFn db)
    let r := dotBwd (toFn xa) (toFn xb) (g u 0)
    let bw := if fn = "dot" then (List.range n).map r.1 ++ (List.range n).map r.2
              else (List.range n).map (fun i => r.1 i + r.2 i)
    let m := (fDot n (lift (toFn xa) (toFn da)) (lift (toFn xb) (toFn db))).d
    some ⟨[pr], [fw], bw, [m]⟩
  | "cross" =>
    let a := toFn (x.take 3); let b := toFn (x.drop 3)
    let da := toFn (d.take 3); let db := toFn (d.drop 3)
    let r := crossBwd a b (toFn u)
    let l3 := List.range 3
    some ⟨l3.map (fCross a b), l3.map (crossFwd a b da db), l3.map r.1 ++ l3.map r.2,
      l3.map (fun k => (fCross (lift a da) (lift b db) k).d)⟩
  | "mulvm" =>
    match parseDims shape with
    | [n, m] =>
      let l := toFn (x.take n); let dl := toFn (d.take n)
      let r : Nat → Nat → Rat := fun i j => g (x.drop n) (i * m + j)
      let dr : Nat → Nat → Rat := fun i j => g (d.drop n) (i * m + j)
      let rb := mulVMBwd m l r (toFn u)
      some ⟨(List.range m).map (fMulVM n l r), (List.range m).map (mulVMFwd n l dl r dr),
        (List.range n).map rb.1 ++ ((List.range n).flatMap fun i => (List.range m).map (rb.2 i)),
        (List.range m).map (fun j => (fMulVM n (lift l dl) (liftM r dr) j).d)⟩
    | _ => none
  | "mulmv" =>
    match parseDims shape with
    | [n, m] =>
      let l : Nat → Nat → Rat := fun i j => g x (i * m + j)
      let dl : Nat → Nat → Rat := fun i j => g d (i * m + j)
      let r := toFn (x.drop (n * m)); let dr := toFn (d.drop (n * m))
      let rb := mulMVBwd n l r (toFn u)
      some ⟨(List.range n).map (fMulMV m l r), (List.range n).map (mulMVFwd m l dl r dr),
        ((List.range n).flatMap fun i => (List.range m).map (rb.1 i)) ++ (List.range m).map rb.2,
        (List.range n).map (fun i => (fMulMV m (liftM l dl) (lift r dr) i).d)⟩
    | _ => none
  | "mulmm" =>
    match parseDims shape with
    | [rr, nn, cc] =>
      let l : Nat → Nat → Rat := fun i k => g x (i * nn + k)
      let dl : Nat → Nat → Rat := fun i k => g d (i * nn + k)
      let r : Nat → Nat → Rat := fun k j => g (x.drop (rr * nn)) (k * cc + j)
      let dr : Nat → Nat → Rat := fun k j => g (d.drop (rr * nn)) (k * cc + j)
      let uu : Nat → Nat → Rat := fun i j => g u (i * cc + j)
      let rb := mulMMBwd rr cc l r uu
      let grid (a b : Nat) (f : Nat → Nat → Rat) := (List.range a).flatMap fun i => (List.range b).map (f i)
      some ⟨grid rr cc (fMulMM nn l r), grid rr cc (mulMMFwd nn l dl r dr),
        grid rr nn rb.1 ++ grid nn cc rb.2,
        grid rr cc (fun i j => (fMulMM nn (liftM l dl) (liftM r dr) i j).d)⟩
    | _ => none
  | "transpose" =>
    match parseDims shape with
    | [rr, cc] =>
      let m : Nat → Nat → Rat := fun i j => g x (i * cc + j)
      let dm : Nat → Nat → Rat := fun i j => g d (i * cc + j)
      let uu : Nat → Nat → Rat := fun i j => g u (i * rr + j)
      let grid (a b : Nat) (f : Nat → Nat → Rat) := (List.range a).flatMap fun i => (List.range b).map (f i)
      some ⟨grid cc rr (fTranspose m), grid cc rr (transposeFwd dm), grid rr cc (transposeBwd uu),
        grid cc rr (fun i j => (fTranspose (liftM m dm) i j).d)⟩
    | _ => none
  | "det" =>
    match parseDims shape with
    | [n] =>
      some (byDual (fun xs => [fDet n (fun i j => gd xs (i * n + j))]) x d u)
    | _ => none
  | "reflect" =>
    let n := (shapeCount shape).getD 0
    some (byDual (fun xs => (List.range n).map
      (fReflect n (toFnD (xs.take n)) (toFnD (xs.drop n)))) x d u)
  | "dst" =>
    some (byDual (fun xs => (List.range 4).map (fDst (toFnD (xs.take 4)) (toFnD (xs.drop 4)))) x d u)
  | _ => none

/-- Element-wise built-in over `count` components: arguments are `arity` blocks of `count`. -/
def elementwise (e : EW) (count : Nat) (x d u : List Rat) : Res :=
  let comp (l : List Rat) (k : Nat) : List Rat := (List.range e.arity).map (fun a => g l (a * count + k))
  let ks := List.range count
  let pr := ks.map (fun k => e.primal (comp x k))
  let fw := ks.map (fun k => e.fwd (comp x k) (comp d k))
  let bwPer := ks.map (fun k => e.bwd (comp x k) (g u k))
  let bw := (List.range e.arity).flatMap fun a => bwPer.map (fun l => g l a)
  let m := ks.map (fun k => (e.dual ((List.range e.arity).map (fun a =>
    (⟨g x (a * count + k), g d (a * count + k)⟩ : Dual)))).d)
  ⟨pr, fw, bw, m⟩

def nums (s : String) : Option (List Rat) :=
  ((s.splitOn " ").filter (· ≠ "")).mapM parseRat

def answer (line : String) : String :=
  match line.splitOn "|" with
  | [hd, xs, ds, us] =>
    match (hd.splitOn " ").filter (· ≠ "") with
    | [id, fn, shape] =>
      match nums xs, nums ds, nums us with
      | some x, some d, some u =>
        let res : Option Res :=
          match ewTable fn, shapeCount shape with
          | some e, some c => some (elementwise e c x d u)
          | _, _ => wholeVec fn shape x d u
        match res with
        | some r =>
          let sh (l : List Rat) := " ".intercalate (l.map showRat)
          s!"{id} P {sh r.p} F {sh r.f} B {sh r.b} M {sh r.m}"
        | none => s!"{id} ERR unknown {fn} {shape}"
      | _, _, _ => s!"{id} ERR numbers"
    | _ => s!"ERR header {hd}"
  | _ => s!"ERR line"

def main (_args : List String) : IO UInt32 := do
  let txt ← (← IO.getStdin).readToEnd
  let out ← IO.getStdout
  for line in txt.splitOn "\n" do
    let l := String.ofList (line.toList.filter (fun c => c ≠ '\r'))
    if (l.toList.filter (fun c => !c.isWhitespace)).isEmpty then continue
    out.putStrLn (answer l)
  return 0

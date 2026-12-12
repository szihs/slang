/-
The derivative rules of Slang's built-in functions, as `source/slang/diff.meta.slang` (commit
986e2f3d82) writes them, for the built-ins whose values are exact on rationals.

Three things are modelled for each built-in:

* its *definition* (what the primal function computes, from the HLSL/Slang definition in
  `hlsl.meta.slang` or the primal substitute in `diff.meta.slang`), written once, generically over
  a small number class `Num`. Evaluated at `Rat` it is the primal value; evaluated at dual numbers
  `Dual` (pairs `p + d·ε` with `ε² = 0`) its `ε` part is the formal derivative of the definition in
  the direction of the input tangents. Comparisons look at the primal part only, so for a
  piecewise definition the dual evaluation is the derivative of the branch the primal takes, which
  is the derivative wherever the input is not on a branch boundary (a kink);
* the source's hand-written forward rule (`[ForwardDerivativeOf(f)]`): primal and tangents in,
  tangent out;
* the source's hand-written backward rule (`[BackwardDerivativeOf(f)]`): primals and the output
  adjoint `dOut` in, one adjoint per differentiable input out. Where the source writes a new
  primal into an `inout` pair, the rule returns that primal too (`lerpBwdPrimal`).

Vectors are `Nat → Rat` read below a length `n`; matrices are `Nat → Nat → Rat` read as
`m r c` (row `r`, column `c`).

The vector and matrix overloads of the element-wise built-ins (`VECTOR_BINARY_DIFF_IMPL`,
`MATRIX_BINARY_DIFF_IMPL`, `VECTOR_MATRIX_TERNARY_DIFF_IMPL`, `UNARY_DERIVATIVE_IMPL`) apply the
scalar rule component by component, so the scalar rule is the whole rule; `DiffRulesOracle.lean`
applies it per component.
-/
namespace Slang.DiffRules

/-! ## Numbers -/

/-- Dual numbers over `Rat`: `p + d·ε` with `ε² = 0`. -/
structure Dual where
  p : Rat
  d : Rat
deriving Repr

/-- Round toward zero (HLSL `trunc`). -/
def rtrunc (q : Rat) : Rat := if q < 0 then -((Rat.floor (-q) : Int) : Rat) else ((Rat.floor q : Int) : Rat)

/-- Round down (HLSL `floor`). -/
def rfloor (q : Rat) : Rat := ((Rat.floor q : Int) : Rat)

/-- The operations the definitions below use. `val` is the primal value (comparisons look at it
only). `flr` and `trn` are floor and trunc: piecewise constant, so their derivative is 0 away from
integers. `div` is only used where the divisor is not zero. -/
class Num (α : Type) where
  add : α → α → α
  sub : α → α → α
  mul : α → α → α
  neg : α → α
  div : α → α → α
  lit : Rat → α
  val : α → Rat
  flr : α → α
  trn : α → α

instance : Num Rat where
  add := (· + ·)
  sub := (· - ·)
  mul := (· * ·)
  neg := (- ·)
  div := (· / ·)
  lit := id
  val := id
  flr := rfloor
  trn := rtrunc

instance : Num Dual where
  add a b := ⟨a.p + b.p, a.d + b.d⟩
  sub a b := ⟨a.p - b.p, a.d - b.d⟩
  mul a b := ⟨a.p * b.p, a.p * b.d + a.d * b.p⟩
  neg a := ⟨-a.p, -a.d⟩
  div a b := ⟨a.p / b.p, (a.d * b.p - a.p * b.d) / (b.p * b.p)⟩
  lit r := ⟨r, 0⟩
  val a := a.p
  flr a := ⟨rfloor a.p, 0⟩
  trn a := ⟨rtrunc a.p, 0⟩

/-- Sum of `f 0, ..., f (n-1)`, over any `Num`. -/
def gsum {α : Type} [Num α] : Nat → (Nat → α) → α
  | 0, _ => Num.lit 0
  | n + 1, f => Num.add (gsum n f) (f n)

/-- Sum over `Rat`. -/
def sumN : Nat → (Nat → Rat) → Rat
  | 0, _ => 0
  | n + 1, f => sumN n f + f n

/-- A dual vector from primal values and tangents. -/
def lift (x v : Nat → Rat) : Nat → Dual := fun i => ⟨x i, v i⟩

/-- A dual matrix from primal values and tangents. -/
def liftM (x v : Nat → Nat → Rat) : Nat → Nat → Dual := fun r c => ⟨x r c, v r c⟩

/-! ## Definitions of the built-ins (generic: `Rat` gives the value, `Dual` the derivative) -/

section Defs
variable {α : Type} [Num α]
open Num

/-- `abs(x)`. -/
def fAbs (x : α) : α := if val x < 0 then neg x else x
/-- `max(x, y)` (at a tie both arguments have the same value). -/
def fMax (x y : α) : α := if val x < val y then y else x
/-- `min(x, y)`. -/
def fMin (x y : α) : α := if val y < val x then y else x
/-- `clamp(x, lo, hi) = min(max(x, lo), hi)` (the `default` case of `hlsl.meta.slang`). -/
def fClamp (x lo hi : α) : α := fMin (fMax x lo) hi
/-- `saturate(x) = clamp(x, 0, 1)`. -/
def fSat (x : α) : α := fClamp x (lit 0) (lit 1)
/-- `lerp(x, y, s) = x + s * (y - x)`. -/
def fLerp (x y s : α) : α := add x (mul s (sub y x))
/-- `mad(x, y, z) = fma(x, y, z) = x * y + z`. -/
def fMad (x y z : α) : α := add (mul x y) z
/-- `frac(x) = x - floor(x)`. -/
def fFrac (x : α) : α := sub x (flr x)
/-- `fmod(x, y) = x - y * trunc(x / y)` (C `fmod`, HLSL `fmod`). -/
def fFmod (x y : α) : α := sub x (mul y (trn (div x y)))
/-- `copysign(x, y)`: `|x|` with the sign of `y` (no negative zero in `Rat`). -/
def fCopysign (x y : α) : α := if val y < 0 then neg (fAbs x) else fAbs x
/-- `step(e, x) = x >= e ? 1 : 0`. -/
def fStep (e x : α) : α := if val x < val e then lit 0 else lit 1
/-- `smoothstep(lo, hi, x)`, the primal substitute `__smoothstep_impl` (`diff.meta.slang:2575`):
`t = saturate((x - lo) / (hi - lo)); t * t * (3 - 2 * t)`. -/
def fSmooth (lo hi x : α) : α :=
  let t := fSat (div (sub x lo) (sub hi lo))
  mul (mul t t) (sub (lit 3) (mul (lit 2) t))
/-- `dot(a, b)` over the first `n` components. -/
def fDot (n : Nat) (a b : Nat → α) : α := gsum n (fun i => mul (a i) (b i))
/-- `cross(a, b)`, component `k`. -/
def fCross (a b : Nat → α) : Nat → α := fun k =>
  match k with
  | 0 => sub (mul (a 1) (b 2)) (mul (a 2) (b 1))
  | 1 => sub (mul (a 2) (b 0)) (mul (a 0) (b 2))
  | _ => sub (mul (a 0) (b 1)) (mul (a 1) (b 0))
/-- `mul(v, M)` for `v : vector<n>`, `M : matrix<n, m>`: component `j`. -/
def fMulVM (n : Nat) (v : Nat → α) (m : Nat → Nat → α) : Nat → α := fun j =>
  gsum n (fun i => mul (v i) (m i j))
/-- `mul(M, v)` for `M : matrix<n, m>`, `v : vector<m>`: component `i`. -/
def fMulMV (m : Nat) (a : Nat → Nat → α) (v : Nat → α) : Nat → α := fun i =>
  gsum m (fun j => mul (a i j) (v j))
/-- `mul(A, B)` for `A : matrix<r, n>`, `B : matrix<n, c>`. -/
def fMulMM (n : Nat) (a b : Nat → Nat → α) : Nat → Nat → α := fun r c =>
  gsum n (fun k => mul (a r k) (b k c))
/-- `transpose(M)`. -/
def fTranspose (m : Nat → Nat → α) : Nat → Nat → α := fun r c => m c r
/-- `reflect(i, n) = i - n * (2 * dot(i, n))` (`__reflect_impl`, `diff.meta.slang:2689`). -/
def fReflect (k : Nat) (i nv : Nat → α) : Nat → α := fun j =>
  sub (i j) (mul (nv j) (mul (lit 2) (fDot k i nv)))
/-- `dst(a, b) = (1, a.y * b.y, a.z, b.w)` (`__dst_impl`, `diff.meta.slang:2769`). -/
def fDst (a b : Nat → α) : Nat → α := fun j =>
  match j with
  | 0 => lit 1
  | 1 => mul (a 1) (b 1)
  | 2 => a 2
  | _ => b 3

/-- `__determinant_impl` (`diff.meta.slang:2794-2825`), the function the compiler differentiates
for `determinant`, for N = 1, 2, 3, 4 (other N give 0 there). -/
def fDet (n : Nat) (m : Nat → Nat → α) : α :=
  match n with
  | 1 => m 0 0
  | 2 => sub (mul (m 0 0) (m 1 1)) (mul (m 0 1) (m 1 0))
  | 3 =>
    add (sub (mul (m 0 0) (sub (mul (m 1 1) (m 2 2)) (mul (m 2 1) (m 1 2))))
             (mul (m 1 0) (sub (mul (m 0 1) (m 2 2)) (mul (m 2 1) (m 0 2)))))
        (mul (m 2 0) (sub (mul (m 0 1) (m 1 2)) (mul (m 1 1) (m 0 2))))
  | 4 =>
    let s00 := sub (mul (m 2 2) (m 3 3)) (mul (m 3 2) (m 2 3))
    let s01 := sub (mul (m 2 1) (m 3 3)) (mul (m 3 1) (m 2 3))
    let s02 := sub (mul (m 2 1) (m 3 2)) (mul (m 3 1) (m 2 2))
    let s03 := sub (mul (m 2 0) (m 3 3)) (mul (m 3 0) (m 2 3))
    let s04 := sub (mul (m 2 0) (m 3 2)) (mul (m 3 0) (m 2 2))
    let s05 := sub (mul (m 2 0) (m 3 1)) (mul (m 3 0) (m 2 1))
    sub (add (sub (mul (m 0 0) (add (sub (mul (m 1 1) s00) (mul (m 1 2) s01)) (mul (m 1 3) s02)))
                  (mul (m 0 1) (add (sub (mul (m 1 0) s00) (mul (m 1 2) s03)) (mul (m 1 3) s04))))
             (mul (m 0 2) (add (sub (mul (m 1 0) s01) (mul (m 1 1) s03)) (mul (m 1 3) s05))))
        (mul (m 0 3) (add (sub (mul (m 1 0) s02) (mul (m 1 1) s04)) (mul (m 1 2) s05)))
  | _ => lit 0

end Defs

/-! ## The source's forward rules (`[ForwardDerivativeOf]`): tangent of the result -/

/-- `SLANG_SIGN(x)` (`diff.meta.slang:2173`): 1, 0 or -1. -/
def sgn (x : Rat) : Rat := if x > 0 then 1 else if x = 0 then 0 else -1

/-- `abs` (:2176): `SLANG_SIGN(x) * dx`. -/
def absFwd (x dx : Rat) : Rat := sgn x * dx
/-- `saturate` (:2178): 0 outside `[0, 1]`, `dx` inside, the end points included. -/
def satFwd (x dx : Rat) : Rat := if x < 0 ∨ x > 1 then 0 else dx
/-- `frac` (:2180): `dx`. -/
def fracFwd (_x dx : Rat) : Rat := dx
/-- `max` (:2351-2357): the larger one's tangent; at a tie the mean of both. -/
def maxFwd (x y dx dy : Rat) : Rat := if x > y then dx else if x < y then dy else (dx + dy) / 2
/-- `min` (:2378-2384). -/
def minFwd (x y dx dy : Rat) : Rat := if x < y then dx else if x > y then dy else (dx + dy) / 2
/-- `clamp` (:2503-2508): `dx` inside `[lo, hi]` (end points included), else `dlo` below, else `dhi`. -/
def clampFwd (x lo hi dx dlo dhi : Rat) : Rat :=
  if x ≥ lo ∧ x ≤ hi then dx else if x < lo then dlo else dhi
/-- `lerp` (:2480-2486). -/
def lerpFwd (x y s dx dy ds : Rat) : Rat := ((1 - s) * dx + s * dy) + (y - x) * ds
/-- `mad` and `fma` (:2530-2535, :2553-2558). -/
def madFwd (x y _z dx dy dz : Rat) : Rat := (y * dx + x * dy) + dz
/-- `fmod` (:2285-2288): `dx` only. -/
def fmodFwd (_x _y dx _dy : Rat) : Rat := dx
/-- `copysign` coefficient (:2409-2412). -/
def copysignCoeff (x y : Rat) : Rat :=
  let sy : Rat := if y ≥ 0 then 1 else -1
  let sx : Rat := if x ≥ 0 then 1 else -1
  if x = 0 ∨ y = 0 then 0 else sy * sx
/-- `copysign` forward (:2404-2417). -/
def copysignFwd (x y dx _dy : Rat) : Rat := copysignCoeff x y * dx
/-- `dot` (:2615-2627): sum of `x[i] * dy[i] + y[i] * dx[i]`. -/
def dotFwd (n : Nat) (x y dx dy : Nat → Rat) : Rat := sumN n (fun i => x i * dy i + y i * dx i)
/-- `cross` (:2650-2673). -/
def crossFwd (a b da db : Nat → Rat) : Nat → Rat := fun k =>
  match k with
  | 0 => da 1 * b 2 + a 1 * db 2 - da 2 * b 1 - a 2 * db 1
  | 1 => da 2 * b 0 + a 2 * db 0 - da 0 * b 2 - a 0 * db 2
  | _ => da 0 * b 1 + a 0 * db 1 - da 1 * b 0 - a 1 * db 0
/-- `mul(vector, matrix)` (:1491-1496): `mul(dl, R) + mul(l, dR)`. -/
def mulVMFwd (n : Nat) (l dl : Nat → Rat) (r dr : Nat → Nat → Rat) : Nat → Rat := fun j =>
  sumN n (fun i => dl i * r i j) + sumN n (fun i => l i * dr i j)
/-- `mul(matrix, vector)` (:1528-1533). -/
def mulMVFwd (m : Nat) (l dl : Nat → Nat → Rat) (r dr : Nat → Rat) : Nat → Rat := fun i =>
  sumN m (fun j => dl i j * r j) + sumN m (fun j => l i j * dr j)
/-- `mul(matrix, matrix)` (:1565-1570). -/
def mulMMFwd (n : Nat) (l dl r dr : Nat → Nat → Rat) : Nat → Nat → Rat := fun i j =>
  sumN n (fun k => dl i k * r k j) + sumN n (fun k => l i k * dr k j)
/-- `transpose` (:1470-1473). -/
def transposeFwd (dm : Nat → Nat → Rat) : Nat → Nat → Rat := fun r c => dm c r

/-! ## The source's backward rules (`[BackwardDerivativeOf]`): adjoint of each input -/

def absBwd (x u : Rat) : Rat := sgn x * u
def satBwd (x u : Rat) : Rat := if x < 0 ∨ x > 1 then 0 else u
def fracBwd (_x u : Rat) : Rat := u
/-- `max` (:2362-2366): (adjoint of x, adjoint of y). -/
def maxBwd (x y u : Rat) : Rat × Rat :=
  (if x > y then u else if x < y then 0 else u / 2,
   if y > x then u else if y < x then 0 else u / 2)
/-- `min` (:2389-2393). -/
def minBwd (x y u : Rat) : Rat × Rat :=
  (if x < y then u else if x > y then 0 else u / 2,
   if y < x then u else if y > x then 0 else u / 2)
/-- `clamp` (:2512-2519): (x, lo, hi). -/
def clampBwd (x lo hi u : Rat) : Rat × Rat × Rat :=
  (if x ≥ lo ∧ x ≤ hi then u else 0, if x < lo then u else 0, if x > hi then u else 0)
/-- `lerp` (:2490-2495): adjoints of (x, y, s). -/
def lerpBwd (x y s u : Rat) : Rat × Rat × Rat := ((1 - s) * u, s * u, (y - x) * u)
/-- The primal the backward `lerp` writes back into the `inout` pair of `s` (:2494:
`dps = diffPair(dpy.p, ...)`). -/
def lerpBwdPrimal (_x y _s : Rat) : Rat := y
/-- `mad`, `fma` (:2541-2543, :2564-2566). -/
def madBwd (x y _z u : Rat) : Rat × Rat × Rat := (y * u, x * u, u)
/-- `fmod` (:2292-2296): `dOut` to x, zero to y. -/
def fmodBwd (_x _y u : Rat) : Rat × Rat := (u, 0)
/-- `copysign` (:2422-2431). -/
def copysignBwd (x y u : Rat) : Rat × Rat := (copysignCoeff x y * u, 0)
/-- `dot` (:2632-2643). -/
def dotBwd (x y : Nat → Rat) (u : Rat) : (Nat → Rat) × (Nat → Rat) :=
  (fun i => y i * u, fun i => x i * u)
/-- `cross` (:2678-2695). -/
def crossBwd (a b u : Nat → Rat) : (Nat → Rat) × (Nat → Rat) :=
  (fun k => match k with
    | 0 => -b 2 * u 1 + b 1 * u 2
    | 1 => b 2 * u 0 + -b 0 * u 2
    | _ => -b 1 * u 0 + b 0 * u 1,
   fun k => match k with
    | 0 => a 2 * u 1 + -a 1 * u 2
    | 1 => -a 2 * u 0 + a 0 * u 2
    | _ => a 1 * u 0 + -a 0 * u 1)
/-- `mul(vector<n>, matrix<n, m>)` (:1502-1520). -/
def mulVMBwd (m : Nat) (l : Nat → Rat) (r : Nat → Nat → Rat) (u : Nat → Rat) :
    (Nat → Rat) × (Nat → Nat → Rat) :=
  (fun i => sumN m (fun j => r i j * u j), fun i j => l i * u j)
/-- `mul(matrix<n, m>, vector<m>)` (:1539-1557). -/
def mulMVBwd (n : Nat) (l : Nat → Nat → Rat) (r : Nat → Rat) (u : Nat → Rat) :
    (Nat → Nat → Rat) × (Nat → Rat) :=
  (fun i j => r j * u i, fun j => sumN n (fun i => l i j * u i))
/-- `mul(matrix<R, N>, matrix<N, C>)` (:1576-1608), with the sums in the loop's order folded. -/
def mulMMBwd (rr cc : Nat) (l r : Nat → Nat → Rat) (u : Nat → Nat → Rat) :
    (Nat → Nat → Rat) × (Nat → Nat → Rat) :=
  (fun i k => sumN cc (fun j => r k j * u i j), fun k j => sumN rr (fun i => l i k * u i j))
/-- `transpose` (:1480-1483). -/
def transposeBwd (u : Nat → Nat → Rat) : Nat → Nat → Rat := fun r c => u c r

end Slang.DiffRules

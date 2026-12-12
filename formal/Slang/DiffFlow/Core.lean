/-
# Automatic differentiation through control flow: the model

A small imperative language over exact integers, with three meanings:

* `exec`  — the ordinary meaning;
* `fexec` — forward mode: every differentiable value carries a tangent;
* `rexec` + `bwd` — reverse mode as the compiler does it: a forward sweep that records
  what the backward sweep needs (the branch taken, each loop iteration, every overwritten
  value) in a `Tape`, then a backward sweep `bwd` that walks the program and the tape
  backwards, restores the overwritten values and accumulates adjoints.

Two stores: `r` holds the differentiable (`float`) variables, `i` the non-differentiable
(`int`) ones. A local array `float a[len]` occupies `r` slots `base .. base+len-1`; an
index outside `0 .. len-1` is clamped (the generated programs never index out of bounds; the
oracle reports it if they do).

Every meaning takes a fuel argument; fuel goes down by one at every step of the derivation,
so a run that terminates terminates for every larger fuel, and `none` means "ran out of fuel".
Function calls are modelled by `call b`: the callee body `b` (already renamed to fresh
variables by the program generator) runs with its own `return` scope, which is what inlining
does; the chain rule for calls is then a consequence of the theorems about sequencing.

Derived statements (`forS`, `whileS`, `doWhileS`, `switchS`) are defined at the end.
-/
namespace Slang.DiffFlow

abbrev Env := Nat → Int

def upd (f : Env) (x : Nat) (v : Int) : Env := fun y => if y = x then v else f y

def vadd (u v : Env) : Env := fun k => u k + v k
def vzero : Env := fun _ => 0
def single (x : Nat) (s : Int) : Env := fun k => if k = x then s else 0

/-- Integer (non-differentiable) expressions. -/
inductive IExpr where
  | lit (c : Int)
  | var (k : Nat)
  | add (a b : IExpr)
  | sub (a b : IExpr)
  | mul (a b : IExpr)
  deriving Repr, Inhabited

def IExpr.eval (ie : Env) : IExpr → Int
  | .lit c => c
  | .var k => ie k
  | .add a b => a.eval ie + b.eval ie
  | .sub a b => a.eval ie - b.eval ie
  | .mul a b => a.eval ie * b.eval ie

/-- The slot of `a[v]` for an array of length `len` (clamped into range). -/
def clampIdx (len : Nat) (v : Int) : Nat :=
  if v < 0 then 0 else min v.toNat (len - 1)

structure St where
  r : Env
  i : Env

/-- Differentiable (`float`) expressions. `ofInt` converts an integer; its derivative is 0. -/
inductive RExpr where
  | lit (c : Int)
  | var (x : Nat)
  | arr (base len : Nat) (ix : IExpr)
  | ofInt (e : IExpr)
  | add (a b : RExpr)
  | sub (a b : RExpr)
  | mul (a b : RExpr)
  | neg (a : RExpr)
  deriving Repr, Inhabited

def RExpr.eval (st : St) : RExpr → Int
  | .lit c => c
  | .var x => st.r x
  | .arr b l ix => st.r (b + clampIdx l (ix.eval st.i))
  | .ofInt e => e.eval st.i
  | .add a b => a.eval st + b.eval st
  | .sub a b => a.eval st - b.eval st
  | .mul a b => a.eval st * b.eval st
  | .neg a => - a.eval st

/-- Forward mode of an expression: its tangent, given the tangents `t` of the variables. -/
def RExpr.tan (st : St) (t : Env) : RExpr → Int
  | .lit _ => 0
  | .var x => t x
  | .arr b l ix => t (b + clampIdx l (ix.eval st.i))
  | .ofInt _ => 0
  | .add a b => a.tan st t + b.tan st t
  | .sub a b => a.tan st t - b.tan st t
  | .mul a b => a.eval st * b.tan st t + a.tan st t * b.eval st
  | .neg a => - a.tan st t

/-- Reverse mode of an expression: the adjoint contributions of an output adjoint `s`. -/
def RExpr.bwd (st : St) : RExpr → Int → Env
  | .lit _, _ => vzero
  | .var x, s => single x s
  | .arr b l ix, s => single (b + clampIdx l (ix.eval st.i)) s
  | .ofInt _, _ => vzero
  | .add a b, s => vadd (a.bwd st s) (b.bwd st s)
  | .sub a b, s => vadd (a.bwd st s) (b.bwd st (-s))
  | .mul a b, s => vadd (a.bwd st (s * b.eval st)) (b.bwd st (s * a.eval st))
  | .neg a, s => a.bwd st (-s)

/-- Conditions read only primal values (a differentiable value may decide a branch). -/
inductive Cond where
  | rlt (a b : RExpr)
  | rle (a b : RExpr)
  | ilt (a b : IExpr)
  | ile (a b : IExpr)
  | ieq (a b : IExpr)
  | not (c : Cond)
  | and (a b : Cond)
  | or (a b : Cond)
  | tt
  deriving Repr, Inhabited

def Cond.eval (st : St) : Cond → Bool
  | .rlt a b => decide (a.eval st < b.eval st)
  | .rle a b => decide (a.eval st ≤ b.eval st)
  | .ilt a b => decide (a.eval st.i < b.eval st.i)
  | .ile a b => decide (a.eval st.i ≤ b.eval st.i)
  | .ieq a b => decide (a.eval st.i = b.eval st.i)
  | .not c => !c.eval st
  | .and a b => a.eval st && b.eval st
  | .or a b => a.eval st || b.eval st
  | .tt => true

/-- Statements. `loop m c body step` is `for (; c; step) body` with an optional
`[MaxIters(m)]`; `continue` in `body` goes on to `step`. `blk b` is a block that `break`
leaves (the body of a `switch`); `call b` is a callee body with its own `return` scope. -/
inductive Stmt where
  | skip
  | seq (a b : Stmt)
  | rset (x : Nat) (e : RExpr)
  | aset (base len : Nat) (ix : IExpr) (e : RExpr)
  | iset (k : Nat) (e : IExpr)
  | ite (c : Cond) (a b : Stmt)
  | loop (m : Option Nat) (c : Cond) (body step : Stmt)
  | brk
  | cont
  | ret
  | blk (b : Stmt)
  | call (b : Stmt)
  deriving Repr, Inhabited

inductive Sig where
  | norm | brk | cont | ret
  deriving Repr, DecidableEq, Inhabited

def St.setR (st : St) (x : Nat) (v : Int) : St := { st with r := upd st.r x v }
def St.setI (st : St) (k : Nat) (v : Int) : St := { st with i := upd st.i k v }

/-- The `r` slot an assignment writes. -/
def asetSlot (st : St) (b l : Nat) (ix : IExpr) : Nat := b + clampIdx l (ix.eval st.i)

/-! ## (1) The ordinary meaning -/

def exec : Nat → Stmt → St → Option (Sig × St)
  | 0, _, _ => none
  | _ + 1, .skip, st => some (.norm, st)
  | n + 1, .seq a b, st =>
    match exec n a st with
    | none => none
    | some (.norm, st1) => exec n b st1
    | some (sg, st1) => some (sg, st1)
  | _ + 1, .rset x e, st => some (.norm, st.setR x (e.eval st))
  | _ + 1, .aset b l ix e, st => some (.norm, st.setR (asetSlot st b l ix) (e.eval st))
  | _ + 1, .iset k e, st => some (.norm, st.setI k (e.eval st.i))
  | n + 1, .ite c a b, st => if c.eval st then exec n a st else exec n b st
  | n + 1, .loop m c b k, st =>
    if c.eval st then
      match exec n b st with
      | none => none
      | some (.brk, st1) => some (.norm, st1)
      | some (.ret, st1) => some (.ret, st1)
      | some (_, st1) =>
        match exec n k st1 with
        | none => none
        | some (_, st2) => exec n (.loop m c b k) st2
    else some (.norm, st)
  | _ + 1, .brk, st => some (.brk, st)
  | _ + 1, .cont, st => some (.cont, st)
  | _ + 1, .ret, st => some (.ret, st)
  | n + 1, .blk b, st =>
    match exec n b st with
    | none => none
    | some (.brk, st1) => some (.norm, st1)
    | some (sg, st1) => some (sg, st1)
  | n + 1, .call b, st =>
    match exec n b st with
    | none => none
    | some (_, st1) => some (.norm, st1)

/-! ## (2) Forward mode: the state carries a tangent for every `r` slot -/

def fexec : Nat → Stmt → St → Env → Option (Sig × St × Env)
  | 0, _, _, _ => none
  | _ + 1, .skip, st, t => some (.norm, st, t)
  | n + 1, .seq a b, st, t =>
    match fexec n a st t with
    | none => none
    | some (.norm, st1, t1) => fexec n b st1 t1
    | some (sg, st1, t1) => some (sg, st1, t1)
  | _ + 1, .rset x e, st, t => some (.norm, st.setR x (e.eval st), upd t x (e.tan st t))
  | _ + 1, .aset b l ix e, st, t =>
    some (.norm, st.setR (asetSlot st b l ix) (e.eval st), upd t (asetSlot st b l ix) (e.tan st t))
  | _ + 1, .iset k e, st, t => some (.norm, st.setI k (e.eval st.i), t)
  | n + 1, .ite c a b, st, t => if c.eval st then fexec n a st t else fexec n b st t
  | n + 1, .loop m c b k, st, t =>
    if c.eval st then
      match fexec n b st t with
      | none => none
      | some (.brk, st1, t1) => some (.norm, st1, t1)
      | some (.ret, st1, t1) => some (.ret, st1, t1)
      | some (_, st1, t1) =>
        match fexec n k st1 t1 with
        | none => none
        | some (_, st2, t2) => fexec n (.loop m c b k) st2 t2
    else some (.norm, st, t)
  | _ + 1, .brk, st, t => some (.brk, st, t)
  | _ + 1, .cont, st, t => some (.cont, st, t)
  | _ + 1, .ret, st, t => some (.ret, st, t)
  | n + 1, .blk b, st, t =>
    match fexec n b st t with
    | none => none
    | some (.brk, st1, t1) => some (.norm, st1, t1)
    | some (sg, st1, t1) => some (sg, st1, t1)
  | n + 1, .call b, st, t =>
    match fexec n b st t with
    | none => none
    | some (_, st1, t1) => some (.norm, st1, t1)

/-! ## (3) Reverse mode

The forward sweep `rexec` records a `Tape`:
* `asg x old` / `iasg k old`: an assignment to slot `x` (resolved index) that overwrote `old`;
* `br c t`: an `if` took branch `c`; a loop's test gave `c` (each iteration nests one more
  `br true`, so the number of nested `br true` is the iteration count);
* `pair a b`: the two parts of a sequence (`b = leaf` when the first part left early).
-/

inductive Tape where
  | leaf
  | asg (x : Nat) (old : Int)
  | iasg (k : Nat) (old : Int)
  | pair (a b : Tape)
  | br (c : Bool) (t : Tape)
  deriving Repr, Inhabited

def rexec : Nat → Stmt → St → Option (Sig × St × Tape)
  | 0, _, _ => none
  | _ + 1, .skip, st => some (.norm, st, .leaf)
  | n + 1, .seq a b, st =>
    match rexec n a st with
    | none => none
    | some (.norm, st1, ta) =>
      match rexec n b st1 with
      | none => none
      | some (sg, st2, tb) => some (sg, st2, .pair ta tb)
    | some (sg, st1, ta) => some (sg, st1, .pair ta .leaf)
  | _ + 1, .rset x e, st => some (.norm, st.setR x (e.eval st), .asg x (st.r x))
  | _ + 1, .aset b l ix e, st =>
    some (.norm, st.setR (asetSlot st b l ix) (e.eval st), .asg (asetSlot st b l ix) (st.r (asetSlot st b l ix)))
  | _ + 1, .iset k e, st => some (.norm, st.setI k (e.eval st.i), .iasg k (st.i k))
  | n + 1, .ite c a b, st =>
    if c.eval st then
      match rexec n a st with
      | none => none
      | some (sg, st1, ta) => some (sg, st1, .br true ta)
    else
      match rexec n b st with
      | none => none
      | some (sg, st1, tb) => some (sg, st1, .br false tb)
  | n + 1, .loop m c b k, st =>
    if c.eval st then
      match rexec n b st with
      | none => none
      | some (.brk, st1, tb) => some (.norm, st1, .br true (.pair tb .leaf))
      | some (.ret, st1, tb) => some (.ret, st1, .br true (.pair tb .leaf))
      | some (_, st1, tb) =>
        match rexec n k st1 with
        | none => none
        | some (_, st2, tk) =>
          match rexec n (.loop m c b k) st2 with
          | none => none
          | some (sg, st3, tr) => some (sg, st3, .br true (.pair tb (.pair tk tr)))
    else some (.norm, st, .br false .leaf)
  | _ + 1, .brk, st => some (.brk, st, .leaf)
  | _ + 1, .cont, st => some (.cont, st, .leaf)
  | _ + 1, .ret, st => some (.ret, st, .leaf)
  | n + 1, .blk b, st =>
    match rexec n b st with
    | none => none
    | some (.brk, st1, tb) => some (.norm, st1, .pair tb .leaf)
    | some (sg, st1, tb) => some (sg, st1, .pair tb .leaf)
  | n + 1, .call b, st =>
    match rexec n b st with
    | none => none
    | some (_, st1, tb) => some (.norm, st1, .pair tb .leaf)

/-- The backward sweep. It walks the program and the tape backwards from the final state
`st` and output adjoint `w`; every assignment restores the value it overwrote, then adds
the adjoint of its right-hand side (evaluated in the restored state) and clears the adjoint
of the slot it wrote. -/
def bwd : Stmt → Tape → St → Env → St × Env
  | .seq a b, .pair ta tb, st, w =>
    let p := bwd b tb st w
    bwd a ta p.1 p.2
  | .rset _ e, .asg x old, st, w =>
    let st0 := st.setR x old
    (st0, vadd (upd w x 0) (e.bwd st0 (w x)))
  | .aset _ _ _ e, .asg x old, st, w =>
    let st0 := st.setR x old
    (st0, vadd (upd w x 0) (e.bwd st0 (w x)))
  | .iset _ _, .iasg k old, st, w => (st.setI k old, w)
  | .ite _ a b, .br c t, st, w => if c then bwd a t st w else bwd b t st w
  | .loop m c b k, .br true (.pair tb (.pair tk tr)), st, w =>
    let p1 := bwd (.loop m c b k) tr st w
    let p2 := bwd k tk p1.1 p1.2
    bwd b tb p2.1 p2.2
  | .loop _ _ b _, .br true (.pair tb .leaf), st, w => bwd b tb st w
  | .blk b, .pair tb .leaf, st, w => bwd b tb st w
  | .call b, .pair tb .leaf, st, w => bwd b tb st w
  | _, _, st, w => (st, w)

/-- Reverse mode: the adjoints of the inputs for output adjoint `w`
(`none` when the primal run does not finish within the fuel). -/
def rev (n : Nat) (s : Stmt) (st : St) (w : Env) : Option (Sig × St × Env) :=
  match rexec n s st with
  | none => none
  | some (sg, st1, tp) => some (sg, st1, (bwd s tp st1 w).2)

/-! ## The path a run takes

`pathProg s tp` is the straight-line program (no branch, no loop, no early exit) of the
statements the recorded run executed, in order: the loop iterations unrolled, the branches
taken, nothing after a `break`/`continue`/`return`. `slfwd` is forward mode for straight-line
programs. -/

def pathProg : Stmt → Tape → Stmt
  | .seq a b, .pair ta tb => .seq (pathProg a ta) (pathProg b tb)
  | .rset x e, .asg _ _ => .rset x e
  | .aset b l ix e, .asg _ _ => .aset b l ix e
  | .iset k e, .iasg _ _ => .iset k e
  | .ite _ a b, .br c t => if c then pathProg a t else pathProg b t
  | .loop m c b k, .br true (.pair tb (.pair tk tr)) =>
    .seq (pathProg b tb) (.seq (pathProg k tk) (pathProg (.loop m c b k) tr))
  | .loop _ _ b _, .br true (.pair tb .leaf) => pathProg b tb
  | .blk b, .pair tb .leaf => pathProg b tb
  | .call b, .pair tb .leaf => pathProg b tb
  | _, _ => .skip

/-- Forward mode of a straight-line program (control statements are no-ops). -/
def slfwd : Stmt → St → Env → St × Env
  | .seq a b, st, t => let p := slfwd a st t; slfwd b p.1 p.2
  | .rset x e, st, t => (st.setR x (e.eval st), upd t x (e.tan st t))
  | .aset b l ix e, st, t =>
    (st.setR (asetSlot st b l ix) (e.eval st), upd t (asetSlot st b l ix) (e.tan st t))
  | .iset k e, st, t => (st.setI k (e.eval st.i), t)
  | _, st, t => (st, t)

def Stmt.straight : Stmt → Prop
  | .seq a b => a.straight ∧ b.straight
  | .rset _ _ | .aset _ _ _ _ | .iset _ _ | .skip => True
  | _ => False

/-! ## `[MaxIters(m)]`

The user guide (docs/user-guide/07-autodiff.md:901): the count "will be used by the compiler
to allocate space to store intermediate data. If the actual number of iterations exceeds the
provided maximum, the behavior is undefined." The ordinary and forward meanings ignore `m`.
Reverse mode with `MaxIters` is undefined (`ub`) when some execution of a loop marked
`[MaxIters(m)]` iterates more than `m` times, and is the reverse mode above otherwise. -/

/-- The number of iterations recorded by a loop tape. -/
def loopCount : Tape → Nat
  | .br true (.pair _ (.pair _ tr)) => loopCount tr + 1
  | .br true _ => 1
  | _ => 0

/-- Every execution of every `[MaxIters(m)]` loop recorded in the tape iterated at most `m`
times. -/
def itersOK : Stmt → Tape → Bool
  | .seq a b, .pair ta tb => itersOK a ta && itersOK b tb
  | .ite _ a b, .br c t => if c then itersOK a t else itersOK b t
  | .loop m c b k, .br true (.pair tb (.pair tk tr)) =>
    (match m with | some mm => decide (loopCount (.br true (.pair tb (.pair tk tr))) ≤ mm) | none => true) &&
      itersOK b tb && itersOK k tk && itersOK (.loop m c b k) tr
  | .loop m _ b _, .br true (.pair tb .leaf) =>
    (match m with | some mm => decide (1 ≤ mm) | none => true) && itersOK b tb
  | .loop m _ _ _, .br true _ =>
    (match m with | some mm => decide (1 ≤ mm) | none => true)
  | .blk b, .pair tb .leaf => itersOK b tb
  | .call b, .pair tb .leaf => itersOK b tb
  | _, _ => true

inductive RevM where
  | ok (sg : Sig) (st : St) (adj : Env)
  | ub
  | noFuel

def revM (n : Nat) (s : Stmt) (st : St) (w : Env) : RevM :=
  match rexec n s st with
  | none => .noFuel
  | some (sg, st1, tp) => if itersOK s tp then .ok sg st1 (bwd s tp st1 w).2 else .ub

/-! ## Well-formedness: every `r` slot a program touches is below `N` -/

def RExpr.WF (N : Nat) : RExpr → Prop
  | .var x => x < N
  | .arr b l _ => 0 < l ∧ b + l ≤ N
  | .add a b | .sub a b | .mul a b => a.WF N ∧ b.WF N
  | .neg a => a.WF N
  | .lit _ | .ofInt _ => True

def Stmt.WF (N : Nat) : Stmt → Prop
  | .seq a b => a.WF N ∧ b.WF N
  | .rset x e => x < N ∧ e.WF N
  | .aset b l _ e => 0 < l ∧ b + l ≤ N ∧ e.WF N
  | .ite _ a b => a.WF N ∧ b.WF N
  | .loop _ _ b k => b.WF N ∧ k.WF N
  | .blk b | .call b => b.WF N
  | _ => True

/-! ## Finite sums and the dot product over slots `0 .. N-1` -/

def sumTo : Nat → (Nat → Int) → Int
  | 0, _ => 0
  | n + 1, f => sumTo n f + f n

def dot (N : Nat) (u v : Env) : Int := sumTo N (fun k => u k * v k)

/-! ## Derived statements (the generator prints these as Slang `for`, `while`, `do`, `switch`) -/

/-- `for (int i = lo; i < hi; i++) body` with optional `[MaxIters(m)]`. -/
def forS (m : Option Nat) (i : Nat) (lo hi : IExpr) (body : Stmt) : Stmt :=
  .seq (.iset i lo) (.loop m (.ilt (.var i) hi) body (.iset i (.add (.var i) (.lit 1))))

/-- `while (c) body`. -/
def whileS (m : Option Nat) (c : Cond) (body : Stmt) : Stmt := .loop m c body .skip

/-- `do body while (c)`, with a fresh integer flag `f` that makes the first test pass;
`continue` in `body` goes to the test, as in a `do` loop. -/
def doWhileS (m : Option Nat) (f : Nat) (body : Stmt) (c : Cond) : Stmt :=
  .seq (.iset f (.lit 1))
    (.loop m (.or (.ieq (.var f) (.lit 1)) c) (.seq (.iset f (.lit 0)) body) .skip)

/-- `switch (e) { case l₀: b₀ ... case lₙ₋₁: bₙ₋₁ default: d }` with C fall-through, using a
fresh integer `k` for the index of the first case that runs: case `j` runs exactly when the
selected index is at most `j`, until a `break` leaves the block. -/
def switchS (k : Nat) (e : IExpr) (cases : List (Int × Stmt)) (dflt : Stmt) : Stmt :=
  let n := cases.length
  -- k := index of the first label equal to e (n for default); assigned last-to-first
  let sel := (cases.zipIdx.reverse).foldl
    (fun acc (p : (Int × Stmt) × Nat) =>
      .seq acc (.ite (.ieq e (.lit p.1.1)) (.iset k (.lit p.2)) .skip)) (.iset k (.lit n))
  let bodies := (cases.zipIdx.map (fun (p : (Int × Stmt) × Nat) =>
      .ite (.ile (.var k) (.lit p.2)) p.1.2 .skip))
  .blk (.seq sel (bodies.foldr .seq (.seq dflt .skip)))

end Slang.DiffFlow

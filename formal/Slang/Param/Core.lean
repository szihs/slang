/-
A small model of one call with `in`, `out` and `inout` parameters, used for the proofs.

Memory is a flat store `Nat → Int`; every scalar place (a variable, a struct field, an array
element) is one location. A struct or array argument is modelled as several scalar parameters,
one per element, so "two argument places overlap" becomes "two parameters are bound to the same
location".

The callee body is a straight-line list of assignments. A statement writes either a parameter or
a global location, and its right-hand side reads literals, parameters and global locations.

Two meanings for the call:

* `runCopy` (copy-in/copy-out, the reading of the spec's `declarations.md:212-216`): every
  parameter is a private slot of the callee. `in` and `inout` slots start with the argument's
  value, an `out` slot starts with 0 (the value of an uninitialized `out` is not fixed by any
  document; 0 is one possible value). On return, every `out` and `inout` slot is written back to
  its argument location, parameters in left-to-right order.
* `runRef` (by reference, what C++ `T&` gives): `out` and `inout` parameters are the argument
  locations themselves; `in` parameters are private slots in both meanings (C++ by-value).
-/
namespace Slang.Param.Core

abbrev Store := Nat → Int

/-- `upd s l v` is the store `s` with location `l` set to `v`. -/
def upd (s : Store) (l : Nat) (v : Int) : Store := fun x => if x = l then v else s x

@[simp] theorem upd_same (s : Store) (l : Nat) (v : Int) : upd s l v l = v := by simp [upd]
@[simp] theorem upd_other (s : Store) (l x : Nat) (v : Int) (h : x ≠ l) : upd s l v x = s x := by
  simp [upd, h]

inductive Mode | inn | out | inout
  deriving DecidableEq, Repr

/-- What a statement reads or writes: parameter `i` of the callee, or global location `l`. -/
inductive Ref | par (i : Nat) | glob (l : Nat)
  deriving DecidableEq, Repr

inductive E | lit (n : Int) | rd (r : Ref) | add (a b : E) | mul (a b : E)
  deriving Repr

structure St where
  t : Ref
  e : E
  deriving Repr

/-- One call: `n` parameters with modes `mode i`, parameter `i` bound to the argument location
`args i`, and the callee body. -/
structure Call where
  n : Nat
  mode : Nat → Mode
  args : Nat → Nat
  body : List St

/-- Parameter binding: `some l` means the parameter is location `l` of the store; `none` means
the parameter is the callee's private slot. -/
abbrev Bind := Nat → Option Nat

def rdRef (bind : Bind) (loc sto : Store) : Ref → Int
  | .par i => match bind i with
    | some l => sto l
    | none => loc i
  | .glob l => sto l

def ev (bind : Bind) (loc sto : Store) : E → Int
  | .lit n => n
  | .rd r => rdRef bind loc sto r
  | .add a b => ev bind loc sto a + ev bind loc sto b
  | .mul a b => ev bind loc sto a * ev bind loc sto b

def step (bind : Bind) (st : Store × Store) (s : St) : Store × Store :=
  let v := ev bind st.1 st.2 s.e
  match s.t with
  | .par i => match bind i with
    | some l => (st.1, upd st.2 l v)
    | none => (upd st.1 i v, st.2)
  | .glob l => (st.1, upd st.2 l v)

def exec (bind : Bind) (st : Store × Store) (body : List St) : Store × Store :=
  body.foldl (step bind) st

/-- Copy-out of the private slots `loc`, parameters taken in the order of `order`. -/
def writeBack (c : Call) (loc : Store) (order : List Nat) (sto : Store) : Store :=
  order.foldl (fun s i => if c.mode i = .inn then s else upd s (c.args i) (loc i)) sto

def copyBind : Bind := fun _ => none

def copyEntry (c : Call) (sto : Store) : Store :=
  fun i => if c.mode i = .out then 0 else sto (c.args i)

/-- Copy-in/copy-out, write-back left to right. -/
def runCopy (c : Call) (sto : Store) : Store :=
  let r := exec copyBind (copyEntry c sto, sto) c.body
  writeBack c r.1 (List.range c.n) r.2

/-- Copy-in/copy-out, write-back right to left. -/
def runCopyRL (c : Call) (sto : Store) : Store :=
  let r := exec copyBind (copyEntry c sto, sto) c.body
  writeBack c r.1 (List.range c.n).reverse r.2

def refBind (c : Call) : Bind := fun i => if i < c.n ∧ c.mode i ≠ .inn then some (c.args i) else none

/-- By reference: `out`/`inout` parameters are the argument locations. -/
def runRef (c : Call) (sto : Store) : Store :=
  (exec (refBind c) (fun i => sto (c.args i), sto) c.body).2

/-- By reference for every parameter, `in` included (an `in` parameter passed as a borrow). -/
def runBorrow (c : Call) (sto : Store) : Store :=
  let b : Bind := fun i => if i < c.n then some (c.args i) else none
  (exec b (fun _ => 0, sto) c.body).2

/-! ## The side conditions of the agreement theorem -/

/-- Parameter `i` is written back under copy-in/copy-out. -/
def Writes (c : Call) (i : Nat) : Prop := i < c.n ∧ c.mode i ≠ .inn

def parsOf : E → List Nat
  | .lit _ => []
  | .rd (.par i) => [i]
  | .rd (.glob _) => []
  | .add a b => parsOf a ++ parsOf b
  | .mul a b => parsOf a ++ parsOf b

def globsOfE : E → List Nat
  | .lit _ => []
  | .rd (.par _) => []
  | .rd (.glob l) => [l]
  | .add a b => globsOfE a ++ globsOfE b
  | .mul a b => globsOfE a ++ globsOfE b

def globsOfS (s : St) : List Nat :=
  (match s.t with | .glob l => [l] | .par _ => []) ++ globsOfE s.e

def globsOf (body : List St) : List Nat := body.flatMap globsOfS

/-- (1) No two written-back parameters are bound to the same location. -/
def NoArgAlias (c : Call) : Prop :=
  ∀ i j, Writes c i → Writes c j → c.args i = c.args j → i = j

/-- (2) No written-back parameter is bound to a global location the body reads or writes. -/
def NoGlobalAlias (c : Call) : Prop :=
  ∀ i, Writes c i → ∀ l ∈ globsOf c.body, l ≠ c.args i

/-- Every parameter the body mentions exists. -/
def WellFormed (c : Call) : Prop :=
  (∀ s ∈ c.body, (∀ i, s.t = .par i → i < c.n) ∧ ∀ i ∈ parsOf s.e, i < c.n)

/-- The parameters written so far, after statement `s`. -/
def nextW (s : St) (w : List Nat) : List Nat :=
  match s.t with | .par i => i :: w | .glob _ => w

/-- (3) Every `out` parameter is written before it is read, and is written by the end.
`w` is the list of parameters written so far. -/
def OutsAssigned (c : Call) : List Nat → List St → Prop
  | w, [] => ∀ i, i < c.n → c.mode i = .out → i ∈ w
  | w, s :: rest =>
    (∀ i ∈ parsOf s.e, c.mode i = .out → i ∈ w) ∧
    OutsAssigned c (nextW s w) rest

end Slang.Param.Core

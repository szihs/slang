/-
A model of Slang's differentiable type system and of the signatures of `fwd_diff(f)` and
`bwd_diff(f)`, written from the documents (commit 986e2f3d82):

* user guide `docs/user-guide/07-autodiff.md` (cited as `guide:LINE`);
* the doc comments of `IDifferentiable`, `DifferentialPair` and `DifferentialPtrPair` in
  `source/slang/core.meta.slang:546-561, :803-826, :886-913` (cited as `core:LINE`), which are the
  published standard-library reference;
* design notes `docs/design/autodiff/types.md` and `decorators.md` where they speak about
  user-visible behaviour.

Where the documents do not decide a question the model makes a choice and says so in a comment
marked `UNDETERMINED`.

Types (`Ty`). Scalars, vectors and matrices of a scalar kind; arrays; structs (with a flag that
says whether the struct declares `: IDifferentiable`, and fields that may be `no_diff`); a
hand-written `IDifferentiable` type with a user-chosen `Differential`; a generic parameter with or
without the `IDifferentiable` constraint and the associated type `T.Differential`;
`DifferentialPair<T>`; an `IDifferentiablePtrType` type and `DifferentialPtrPair<T>`; `Tuple<...>`;
`Optional<T>`; the struct synthesized for a `Differential`; `void`.
-/
namespace Slang.DiffSig

inductive Scalar where
  | f32 | f64 | f16 | i32 | u32 | bool
  deriving DecidableEq, Repr

/-- guide:186, :192-193: float, double, half (and their vectors and matrices) are differentiable;
integer and bool types are not. -/
def Scalar.isFloat : Scalar → Bool
  | .f32 | .f64 | .f16 => true
  | _ => false

inductive Ty where
  | scalar (s : Scalar)
  | vec (s : Scalar) (n : Nat)
  | mat (s : Scalar) (r c : Nat)
  | arr (t : Ty) (n : Nat)
  /-- `struct name [: IDifferentiable] { fields }`; a field is `(no_diff?, type)`. -/
  | strct (name : String) (conforms : Bool) (fields : List (Bool × Ty))
  /-- A type that conforms to `IDifferentiable` by hand with `typealias Differential = d`. -/
  | custom (name : String) (d : Ty)
  /-- A generic type parameter `T` (`constrained`: `T : IDifferentiable`). -/
  | gen (name : String) (constrained : Bool)
  /-- The associated type `t.Differential` of an abstract (generic) type. -/
  | assoc (t : Ty)
  | pair (t : Ty)
  /-- A type conforming to `IDifferentiablePtrType` whose `Differential` is itself
  (the only form the guide shows, guide:355-362). -/
  | ptr (name : String)
  | ptrPair (t : Ty)
  | tuple (ts : List Ty)
  | opt (t : Ty)
  /-- The struct synthesized as the `Differential` of a struct (guide:239-257); `fields` are the
  differentials of the kept fields. -/
  | synth (name : String) (fields : List Ty)
  | void
  deriving Repr, Inhabited

mutual
/-- `T : IDifferentiable` (guide:176-195, :303-305, :491-492, :524-525). -/
def isDiff : Ty → Bool
  | .scalar s => s.isFloat
  | .vec s _ => s.isFloat
  | .mat s _ _ => s.isFloat
  | .arr t _ => isDiff t                      -- guide:194
  | .strct _ conf _ => conf                   -- guide:199-208: only by declared conformance
  | .custom _ _ => true
  | .gen _ c => c                             -- guide:491
  | .assoc _ => true                          -- core:548: `Differential : IDifferentiable`
  | .pair t => isDiff t                       -- core:806 `DifferentialPair<T> : IDifferentiable`
  | .ptr _ => false
  | .ptrPair _ => false
  | .tuple ts => isDiffAll ts                 -- guide:195 (UNDETERMINED: "if T is
                                              -- differentiable" read as: every element)
  | .opt t => isDiff t                        -- not in the guide; diff.meta.slang:1392
  | .synth _ _ => true
  | .void => false
def isDiffAll : List Ty → Bool
  | [] => true
  | t :: ts => isDiff t && isDiffAll ts
end

/-- `T : IDifferentiablePtrType` (guide:180, :326-342). -/
def isPtrDiff : Ty → Bool
  | .ptr _ => true
  | .ptrPair _ => true
  | _ => false

/- Structural equality, written out so that it can be used inside the mutual definitions below
(the derived `BEq` of a nested inductive is not available to them). -/
mutual
def tyEq : Ty → Ty → Bool
  | .scalar a, .scalar b => a == b
  | .vec a n, .vec b m => a == b && n == m
  | .mat a r c, .mat b r' c' => a == b && r == r' && c == c'
  | .arr t n, .arr u m => tyEq t u && n == m
  | .strct a ca fa, .strct b cb fb => a == b && ca == cb && fieldsEq fa fb
  | .custom a d, .custom b e => a == b && tyEq d e
  | .gen a c, .gen b d => a == b && c == d
  | .assoc t, .assoc u => tyEq t u
  | .pair t, .pair u => tyEq t u
  | .ptr a, .ptr b => a == b
  | .ptrPair t, .ptrPair u => tyEq t u
  | .tuple ts, .tuple us => listEq ts us
  | .opt t, .opt u => tyEq t u
  | .synth a fs, .synth b gs => a == b && listEq fs gs
  | .void, .void => true
  | _, _ => false
def listEq : List Ty → List Ty → Bool
  | [], [] => true
  | t :: ts, u :: us => tyEq t u && listEq ts us
  | _, _ => false
def fieldsEq : List (Bool × Ty) → List (Bool × Ty) → Bool
  | [], [] => true
  | (a, t) :: ts, (b, u) :: us => a == b && tyEq t u && fieldsEq ts us
  | _, _ => false
end

mutual
/-- `T.Differential` (guide:186, :210-257, :737-776; core:803-813, :893-896). For a type that is
not differentiable the value is not used; the model returns the type itself. -/
def diffOf : Ty → Ty
  | .scalar s => .scalar s                    -- guide:186: same as the primal
  | .vec s n => .vec s n
  | .mat s r c => .mat s r c
  | .arr t n => .arr (diffOf t) n
  | .strct n conf fs =>
      -- guide:225-237: a struct whose fields are all differentiable (and are their own
      -- differential) is its own `Differential`; otherwise (guide:239-257, :758-776) a struct
      -- with one field per differentiable, non-`no_diff` field.
      -- UNDETERMINED by the guide for an empty struct and for fields whose differential differs;
      -- the model follows the compiler's rule (slang-check-expr.cpp:1946).
      if selfDiffFields fs then .strct n conf fs else .synth (n ++ ".Differential") (keptDiffs fs)
  | .custom _ d => d
  | .gen n c => .assoc (.gen n c)
  | .assoc t => .assoc (.assoc t)             -- UNDETERMINED: nothing says T.Differential.Differential
                                              -- is T.Differential for an abstract T
  | .pair t => .pair (diffOf t)               -- core:808
  | .ptr n => .ptr n
  | .ptrPair t => .ptrPair (diffOf t)         -- core:895
  | .tuple ts => .tuple (diffAll ts)
  | .opt t => .opt (diffOf t)
  | .synth n fs => .synth n fs
  | .void => .void
def diffAll : List Ty → List Ty
  | [] => []
  | t :: ts => diffOf t :: diffAll ts
def keptDiffs : List (Bool × Ty) → List Ty
  | [] => []
  | (nd, t) :: fs => if !nd && isDiff t then diffOf t :: keptDiffs fs else keptDiffs fs
def selfDiffFields : List (Bool × Ty) → Bool
  | [] => true
  | (nd, t) :: fs => !nd && isDiff t && tyEq (diffOf t) t && selfDiffFields fs
end

/-! ## Signatures -/

/-- Parameter directions. `ref` stands for every by-reference form the guide names
(guide:712: `ref`, `borrow`, a `groupshared` parameter). -/
inductive Dir where
  | inn | out | inout | ref
  deriving DecidableEq, Repr, Inhabited

structure Param where
  dir : Dir
  noDiff : Bool
  ty : Ty
  deriving Repr, Inhabited

structure Sig where
  params : List Param
  ret : Ty
  retNoDiff : Bool
  deriving Repr, Inhabited

/-- How a parameter takes part in differentiation. -/
inductive PKind where
  | val   -- differentiable value type (IDifferentiable), not `no_diff`
  | ptr   -- IDifferentiablePtrType, not `no_diff`
  | nd    -- everything else
  deriving DecidableEq, Repr

def Param.kind (p : Param) : PKind :=
  if p.noDiff then .nd
  else if isDiff p.ty then .val
  else if isPtrDiff p.ty then .ptr
  else .nd

def Sig.retDiff (s : Sig) : Bool := !s.retNoDiff && isDiff s.ret

/-- One parameter of `fwd_diff(f)` (guide:917-921, :680-685). Directions are unchanged
(guide:920); a differentiable value becomes `DifferentialPair<T>` (guide:918); a pointer type
becomes `DifferentialPtrPair<T>` (guide:919); a `no_diff` or non-differentiable parameter keeps its
type (guide:683). The `no_diff` mark is kept on the result.
UNDETERMINED: guide:696 drops the `out float y` parameter from the forward signature, which
contradicts guide:920; the model follows guide:920. -/
def fwdParam (p : Param) : Param :=
  match p.kind with
  | .val => { p with ty := .pair p.ty }
  | .ptr => { p with ty := .ptrPair p.ty }
  | .nd => p

def fwdRet (s : Sig) : Ty := if s.retDiff then .pair s.ret else s.ret

def fwdSig (s : Sig) : Sig :=
  { params := s.params.map fwdParam, ret := fwdRet s, retNoDiff := s.retNoDiff }

/-- One parameter of `bwd_diff(f)` (guide:946-955), `none` when it is removed. -/
def bwdParam (p : Param) : Option Param :=
  match p.kind, p.dir with
  | .val, .inn => some { p with dir := .inout, ty := .pair p.ty }    -- guide:947
  | .val, .out => some { p with dir := .inn, ty := diffOf p.ty }     -- guide:948
  | .val, .inout => some { p with ty := .pair p.ty }                 -- guide:949
  | .val, .ref => some p                                             -- rejected by sigOK
  | .ptr, _ => some { p with ty := .ptrPair p.ty }                   -- guide:955
  | .nd, .inn => some p                                              -- guide:952
  | .nd, .out => none                                                -- guide:953
  | .nd, .inout => some { p with dir := .inn }                       -- guide:954
  | .nd, .ref => some p

/-- The extra last parameter of `bwd_diff(f)` for a differentiable result (guide:138, :950). -/
def dResultParam (s : Sig) : List Param :=
  if s.retDiff then [{ dir := .inn, noDiff := false, ty := diffOf s.ret }] else []

def bwdSig (s : Sig) : Sig :=
  { params := s.params.filterMap bwdParam ++ dResultParam s, ret := .void, retNoDiff := false }

/-- A `[Differentiable]` signature the documents allow. guide:921, :955: a pointer type only as an
`in` parameter, never `out`, `inout` or the result; guide:712: no by-reference parameter. -/
def paramOK (p : Param) : Bool :=
  (p.dir != .ref) && (p.kind != .ptr || p.dir == .inn)

def sigOK (s : Sig) : Bool :=
  s.params.all paramOK && (s.retNoDiff || !isPtrDiff s.ret)

/-- `fwd_diff` and `bwd_diff` may be applied to an already transformed function only in these
orders (guide:885, :902): any number of `fwd_diff`, then at most one `bwd_diff` outermost. -/
inductive Mode where
  | fwd | bwd
  deriving DecidableEq, Repr

def chainOK : List Mode → Bool
  | [] => true
  | [_] => true
  | .bwd :: _ => false          -- something applied on top of a bwd_diff
  | .fwd :: ms => chainOK ms

/-- Apply a list of modes, innermost first (`[fwd, bwd]` is `bwd_diff(fwd_diff(f))`). -/
def applyModes : List Mode → Sig → Sig
  | [], s => s
  | .fwd :: ms, s => applyModes ms (fwdSig s)
  | .bwd :: ms, s => applyModes ms (bwdSig s)

end Slang.DiffSig

/-
What the specification says, for builtin scalars.

Spec checkout: shader-slang/spec, specification/*.md. Line numbers refer to that checkout.
-/
import Slang.Conv.Scalar
import Slang.Conv.Impl

namespace Slang.Conv.Spec
open Slang.Conv Scalar

/-- Diagnostic the spec prescribes for an implicit conversion. -/
inductive Diag where
  | none           -- in the "allowed" list, expressions-conversions.md:252-266
  | warn           -- "allowed but not recommended", warning, :268-285
  | optInWarn      -- :276, warning only when opted in
  | argOnlyWarn    -- :282, warning only for function-call arguments, literals exempt
  | notImplicit    -- not listed anywhere: no implicit conversion exists
  deriving DecidableEq, Repr

/-- A spec cell together with the GitHub issue it is pending on, if it carries an
"after GitHub issue #NNNNN" marker (:268-269: such a cell is intended, not current, behavior). -/
structure Rule where
  diag : Diag
  pending : Option Nat := none
  /-- Exemption "unless the source is a literal with no precision loss". -/
  literalExempt : Bool := false
  deriving DecidableEq, Repr

def Diag.toString : Diag → String
  | .none => "ok" | .warn => "warn" | .optInWarn => "optin" | .argOnlyWarn => "argonly"
  | .notImplicit => "notimplicit"

/-- The spec's implicit-conversion table for scalars, expressions-conversions.md:247-293. -/
def rule (to fr : Scalar) : Rule :=
  if to = fr then { diag := .none }
  else if fr = .bool ∧ to.isInt then { diag := .none }                                -- :254
  else if fr.isInt ∧ to.isInt ∧ to.width > fr.width ∧ fr.isSigned = to.isSigned then
    { diag := .none }                                                                  -- :255
  else if fr = .f16 ∧ to = .f32 then { diag := .none }                                -- :256
  else if fr = .bool ∧ to.isFloat then { diag := .warn }                              -- :273
  else if fr.isInt ∧ to = .bool then { diag := .warn }                                -- :274
  else if fr.isInt ∧ to.isInt ∧ to.width < fr.width then
    { diag := .warn, pending := some 10516, literalExempt := true }                    -- :275
  else if fr.isInt ∧ to.isInt ∧ to.width = fr.width then
    { diag := .optInWarn, pending := some 12928 }                                      -- :276
  else if fr.isInt ∧ to = .f16 then
    { diag := .warn, pending := some 12979, literalExempt := true }                    -- :277
  else if fr.isInt ∧ (to = .f32 ∨ to = .f64) then
    { diag := .warn, pending := some 12929, literalExempt := true }                    -- :278
  else if fr.isFloat ∧ to = .bool then { diag := .warn }                              -- :279
  else if fr.isFloat ∧ to.isInt then { diag := .warn }                                -- :280
  else if fr.isFloat ∧ to.isFloat ∧ to.width < fr.width then { diag := .warn }        -- :281
  else if fr = .f32 ∧ to = .f64 then { diag := .argOnlyWarn, literalExempt := true }  -- :282
  else { diag := .notImplicit }

/-- Implicit at all (recommended or not). -/
def implicit (to fr : Scalar) : Bool := (rule to fr).diag != .notImplicit

/-- Implicit and recommended (no diagnostic of any kind). -/
def clean (to fr : Scalar) : Bool := (rule to fr).diag == .none

/-! ## Operators (expressions-operators.md) -/

/-- Domain of each operator function: IArithmetic = integers and floats (:45-47),
IComparable = integers, bool and floats (:150-152), ILogical = integers and bool (:94-96). -/
def inDomain : Impl.BinOp → Scalar → Bool
  | .add, s | .mul, s | .div, s | .rem, s => s.isInt || s.isFloat
  | .lt, _ => true
  | .band, s | .shl, s | .land, s => s.isInt || s == .bool

/-- Result type of `T op T` (:39-43, :84-92, :143-148). -/
def resultOf : Impl.BinOp → Scalar → Scalar
  | .lt, _ => .bool
  | _, t => t

/-- The spec's answer for the type of `a op b`:
* `exact t`: both operands already have a type `T` in the operator's domain (or, for shifts,
  the left operand does: `T operator<<(T lhs, int amount)`, :91), so `t` is the result;
* `oneOf ts`: the operands differ, the operator function must be chosen by overload resolution
  after implicit conversion (:285-287), and expressions-overload-resolution.md is a TODO, so
  every `T` reachable from both operands is admissible;
* `none`: no admissible `T`. -/
inductive Answer where
  | exact (t : Scalar)
  | oneOf (ts : List Scalar)
  | none
  deriving DecidableEq, Repr

def binAnswer (op : Impl.BinOp) (a b : Scalar) : Answer :=
  match op with
  | .shl =>
    if inDomain .shl a ∧ implicit .i32 b then .exact a
    else
      let ts := Scalar.all.filter (fun t => inDomain .shl t && implicit t a && implicit .i32 b)
      if ts.isEmpty then .none else .oneOf ts
  | _ =>
    if a = b ∧ inDomain op a then .exact (resultOf op a)
    else
      let ts := Scalar.all.filter (fun t => inDomain op t && implicit t a && implicit t b)
      if ts.isEmpty then .none else .oneOf ((ts.map (resultOf op)).eraseDups)

/-- Unary `-` (IArithmetic, :34), `~` and `!` (ILogical, :84, :88), all `T -> T`. -/
def unDomain : Impl.UnOp → Scalar → Bool
  | .neg, s => s.isInt || s.isFloat
  | .bnot, s | .lnot, s => s.isInt || s == .bool

def unAnswer (op : Impl.UnOp) (a : Scalar) : Answer :=
  if unDomain op a then .exact a
  else
    let ts := Scalar.all.filter (fun t => unDomain op t && implicit t a)
    if ts.isEmpty then .none else .oneOf ts

/-- `T operator?:(bool, T, T)` for all copyable types (:242-251). -/
def selAnswer (a b : Scalar) : Answer :=
  if a = b then .exact a
  else
    let ts := Scalar.all.filter (fun t => implicit t a && implicit t b)
    if ts.isEmpty then .none else .oneOf ts

/-- Does an implementation result agree with the spec answer? -/
def Answer.admits : Answer → Option Scalar → Bool
  | .exact t, some u => t == u
  | .oneOf ts, some u => ts.contains u
  | .none, Option.none => true
  | _, _ => false

end Slang.Conv.Spec

/-
Enumerations: the value of each case and the underlying type.

Sources:
* Spec, specification/types-enum.md "Description":
  "If no underlying type is specified, the default is `int`." "An enumeration has an
  underlying type that serves as both its storage type and the type of its enumerators."
  "If an enumerator is not assigned a value, one is provided. By default, the value is the
  previous enumerator's value incremented by 1. If the value for the first enumerator is
  unspecified, the default is 0. However, if [Flags] is specified for the enumeration, the
  provided value is the previous enumerator's value left-shifted by 1, and the default value
  for the first enumerator is 1." "Multiple enumerators may share the same numeric value."
* Spec, specification/declarations.md:379-381 (the older chapter): first case 0, others "one
  greater than the tag value of the immediately preceding case declaration"; no Flags rule.
* User guide, docs/user-guide/02-conventional-features.md:242-312: `Red = 5, Green, Blue` are
  5, 6, 7; with `[Flags]` "value assignment start[s] from 1 and increment[s] by power of 2".
* The documents do not say what happens when the implicit value leaves the range of the
  underlying type, nor what a Flags case after a case whose value is 0 gets (the spec's
  rule gives `0 << 1 = 0`). The compiler's rule, source/slang/semantic-checking/
  slang-check-decl.cpp:13835-13912 (`_incrementEnumerator`) and 13958-14016, is modelled
  separately as `implValues`: after 0 a Flags case gets 1; an overflowing Flags shift gives 1
  (with warning `EnumCaseImplicitTagValueOverflow`); the +1 rule wraps within the type.
-/
import Slang.Init.BitField

namespace Slang.Init.Enum
open Slang.Init.BitField

/-- A value of the underlying type: reduced modulo `2^bits`, signed or not. -/
def wrapTo (t : IntTy) (v : Int) : Int := reduce t.signed t.bits v

/-- The spec's rule (types-enum.md): implicit = previous + 1, or previous << 1 with [Flags];
first implicit value 0, or 1 with [Flags]. Every value is a value of the underlying type. -/
def specValues (t : IntTy) (flags : Bool) (cases : List (Option Int)) : List Int :=
  let rec go (prev : Option Int) : List (Option Int) → List Int
    | [] => []
    | c :: cs =>
      let v := match c, prev with
        | some e, _ => wrapTo t e
        | none, none => if flags then 1 else 0
        | none, some p => wrapTo t (if flags then p * 2 else p + 1)
      v :: go (some v) cs
  go none cases

/-- The compiler's rule (`_incrementEnumerator`). `prev` is the folded explicit value or the
previous implicit value; an implicit value is a value of the underlying type. -/
def implNext (t : IntTy) (flags : Bool) (prev : Int) : Int :=
  if flags then
    if prev = 0 then 1
    else
      let shifted := (prev * 2) % (2 ^ t.bits : Nat)
      if shifted = 0 then 1 else wrapTo t shifted
  else wrapTo t (wrapTo t prev + 1)

def implValues (t : IntTy) (flags : Bool) (cases : List (Option Int)) : List Int :=
  let rec go (next : Int) : List (Option Int) → List Int
    | [] => []
    | c :: cs =>
      match c with
      | some e => wrapTo t e :: go (implNext t flags e) cs
      | none => next :: go (implNext t flags next) cs
  go (if flags then 1 else 0) cases

/-- A cast of an integer to the enum and back: the value converted to the underlying type
(types-enum.md: the underlying type is the storage type). -/
def roundTrip (t : IntTy) (v : Int) : Int := wrapTo t v

/-- Without [Flags] and without overflow the two rules agree: both are "previous + 1". -/
theorem spec_impl_agree_simple (t : IntTy) (p : Int) (h : wrapTo t p = p) :
    implNext t false p = wrapTo t (p + 1) := by
  simp [implNext, h]

/-- The guide's example `Red = 5, Green, Blue` gives 5, 6, 7 under the spec rule. -/
example : specValues ⟨32, true⟩ false [some 5, none, none] = [5, 6, 7] := by decide

/-- The guide's [Flags] example gives 1, 2, 4, 8. -/
example : specValues ⟨32, true⟩ true [none, none, none, none] = [1, 2, 4, 8] := by decide

/-- The spec's example: Zero 0, One 1, AnotherOne = One 1, Three 3, Max 2147483647. -/
example : specValues ⟨32, true⟩ false [none, none, some 1, some 3, some 2147483647]
    = [0, 1, 1, 3, 2147483647] := by decide

/-- Where the documents and the compiler part: a [Flags] case after `None = 0`. The spec's
rule gives 0, the compiler 1. -/
example : specValues ⟨32, true⟩ true [some 0, none] = [0, 0] := by decide
example : implValues ⟨32, true⟩ true [some 0, none] = [0, 1] := by decide

end Slang.Init.Enum

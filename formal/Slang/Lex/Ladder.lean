/-
The integer typing ladder: `_determineIntegerLiteralType`
(source/slang/parser/slang-parser.cpp:9334-9479, Slang branch) against the table
of expressions-literal.md:94-119, for every 64-bit value, base and suffix.
Structural proof: a case split on the five thresholds the two ladders compare
against, then `simp`. No `decide`, no `bv_decide`.
-/
import Slang.Lex.Spec
import Slang.Lex.Impl

namespace Slang.Lex
namespace Thm

/-- For every value that fits in 64 bits and every suffix, the type chosen by
the implementation is the type the spec's table gives (64-bit pointers). -/
theorem intType_agrees (b : Base) (v : Nat) (u : Bool) (w : Width) (hv : v < 2 ^ 64) :
    (Spec.intType b v ⟨u, w⟩).map Prod.fst = some (Impl.intType v (b == .dec) w u).1 := by
  by_cases a1 : v ≤ 2147483647 <;> by_cases a2 : v = 2147483648 <;>
  by_cases a3 : v ≤ 4294967295 <;> by_cases a4 : v ≤ 9223372036854775807 <;>
  by_cases a5 : v = 9223372036854775808 <;>
  first
  | (exfalso; omega)
  | (have a6 : v ≤ 18446744073709551615 := by omega
     cases b <;> cases u <;> cases w <;>
       simp [Spec.intType, Impl.intType, a1, a2, a3, a4, a5, a6])

/-- The warning column agrees too: the spec marks a row (*) exactly when the
implementation either warns at once or sets `signedMinimumIntException` on a
value whose type stays unsigned (the deferred 40004 of
slang-check-expr.cpp:2521-2526). -/
theorem intWarn_agrees (b : Base) (v : Nat) (u : Bool) (w : Width) (hv : v < 2 ^ 64) :
    (Spec.intType b v ⟨u, w⟩).map Prod.snd =
      some (let r := Impl.intType v (b == .dec) w u
            r.2.2 || (r.2.1 && (r.1 == .uint64 || r.1 == .uintptr))) := by
  by_cases a1 : v ≤ 2147483647 <;> by_cases a2 : v = 2147483648 <;>
  by_cases a3 : v ≤ 4294967295 <;> by_cases a4 : v ≤ 9223372036854775807 <;>
  by_cases a5 : v = 9223372036854775808 <;>
  first
  | (exfalso; omega)
  | (have a6 : v ≤ 18446744073709551615 := by omega
     cases b <;> cases u <;> cases w <;>
       simp [Spec.intType, Impl.intType, a1, a2, a3, a4, a5, a6])

/-- Under unary minus the exceptions agree: the implementation demotes exactly
the literals the spec lists (expressions-literal.md:82-90) and to the same type. -/
theorem minus_exception_agrees (b : Base) (v : Nat) (u : Bool) (w : Width) (hv : v < 2 ^ 64) :
    Spec.minusException b v ⟨u, w⟩ =
      (let r := Impl.intType v (b == .dec) w u
       if r.2.1 then some (if v = 2147483648 then Ty.int else if r.1 == .uintptr then .intptr else .int64)
       else none) := by
  by_cases a1 : v ≤ 2147483647 <;> by_cases a2 : v = 2147483648 <;>
  by_cases a3 : v ≤ 4294967295 <;> by_cases a4 : v ≤ 9223372036854775807 <;>
  by_cases a5 : v = 9223372036854775808 <;>
  first
  | (exfalso; omega)
  | (cases b <;> cases u <;> cases w <;>
       simp [Spec.minusException, Impl.intType, a1, a2, a3, a4, a5] <;> omega)

end Thm
end Slang.Lex

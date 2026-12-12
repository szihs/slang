/-
Agreement and disagreement between the spec model (`Slang.Lex.Spec`,
expressions-literal.md) and the implementation model (`Slang.Lex.Impl`,
slang-lexer.cpp / slang-parser.cpp) for numeric and character literals.

The typing ladder is in `Slang.Lex.Ladder`, the bounded enumerations in
`Slang.Lex.Enum`. The concrete witnesses here are closed by `decide +kernel`
(kernel evaluation; no `native_decide`, no `bv_decide`).
-/
import Slang.Lex.Spec
import Slang.Lex.Impl

namespace Slang.Lex
namespace Thm

/-! ## 3. Witnesses for each family (each one was also run on slangc) -/

theorem w_0x : (Impl.outcome "0x".toList).accepted = true ∧ Spec.outcome "0x".toList = none := by
  decide +kernel
theorem w_0xu : (Impl.outcome "0xu".toList).ty = some .uint ∧ Spec.outcome "0xu".toList = none := by
  decide +kernel
theorem w_09_5 : (Impl.outcome "09.5".toList).accepted = false ∧
    Spec.outcome "09.5".toList = some (.float, 0x41180000, false) := by
  decide +kernel
theorem w_0123e5 : (Impl.outcome "0123e5".toList).accepted = false ∧
    (Spec.outcome "0123e5".toList).map (·.1) = some .float := by
  decide +kernel
theorem w_hex_noexp : (Impl.outcome "0x1.8".toList).accepted = true ∧
    (Impl.outcome "0x1.8".toList).bits = 0x3FC00000 ∧ Spec.outcome "0x1.8".toList = none := by
  decide +kernel
theorem w_hex_dot_p : (Impl.outcome "0x.p1".toList).accepted = true ∧
    Spec.outcome "0x.p1".toList = none := by
  decide +kernel
theorem w_hex_inf : (Impl.outcome "0x#INF".toList).accepted = true ∧
    Spec.outcome "0x#INF".toList = none := by
  decide +kernel
theorem w_underscore : (Impl.outcome "1_000".toList).bits = 1000 ∧
    (Impl.outcome "1_000".toList).accepted = true ∧ Spec.outcome "1_000".toList = none := by
  decide +kernel
/-- The octal path also emits a spurious octal warning on a valid decimal float. -/
theorem w_01_5 : (Impl.outcome "01.5".toList).accepted = true ∧
    (Impl.outcome "01.5".toList).diags = [10002] ∧
    Spec.outcome "01.5".toList = some (.float, 0x3FC00000, false) := by
  decide +kernel

/-! ## 4. Half-precision decimal literals are rounded twice -/

/-- `1 + 2^-11 + 2^-60` written out in decimal, with an `h` suffix. The exact
value lies just above the midpoint between the halves `1` and `1 + 2^-10`, so the
spec's single rounding (rule 3, expressions-literal.md:257) gives `1 + 2^-10`
(0x3C01). fast_float first rounds it to the double `1 + 2^-11` (an exact half-way
point), and `_truncateDouble`'s ties-to-even then gives `1.0` (0x3C00). -/
def halfDR : String :=
  "1.000488281250000000867361737988403547205962240695953369140625h"

theorem w_half_double_rounding :
    Spec.outcome halfDR.toList = some (.half, 0x3C01, false) ∧
    (Impl.outcome halfDR.toList).ty = some .half ∧
    (Impl.outcome halfDR.toList).bits = 0x3C00 := by
  decide +kernel

/-! ## 5. The spec contradicts itself on integer literals -/

/-- lexical-structure.md:91-92 says `010` is decimal ten; expressions-literal.md:38,60-62
says it is (deprecated) octal eight. The implementation follows the latter. -/
theorem spec_octal_conflict :
    (LexStructSpec.intBody "010".toList).map (·.2.1) = some 10 ∧
    Spec.intLit "010".toList = some (.oct, 8, ⟨false, .none⟩) ∧
    (Impl.outcome "010".toList).bits = 8 := by
  decide +kernel

/-- lexical-structure.md:103 gives `l` the type `int64_t`; the table at
expressions-literal.md:96 gives `1000L` the type `int` (example at line 147).
The implementation follows the latter. -/
theorem spec_l_suffix_conflict :
    LexStructSpec.suffixType ['l'] = some (some .int64) ∧
    (Spec.outcome "1000l".toList).map (·.1) = some .int ∧
    (Impl.outcome "1000l".toList).ty = some .int := by
  decide +kernel

/-- lexical-structure.md:98 allows `_` in digits; the grammar of
expressions-literal.md:22-40 does not. The implementation accepts it. -/
theorem spec_underscore_conflict :
    (LexStructSpec.intBody "1_000".toList).map (·.2.1) = some 1000 ∧
    Spec.intLit "1_000".toList = none := by
  decide +kernel

/-! ## 6. Character literals -/

/-- expressions-literal.md:452 limits octal escapes in character literals to
0-255; `_decodeStringEscape` reads up to three octal digits with no range check
on the character-literal path, so `'\777'` is 511. -/
theorem w_char_octal :
    Spec.charLit "'\\777'".toList = none ∧ Impl.charLit "'\\777'".toList = some 511 := by
  decide +kernel

/-- Agreement on simple and escaped characters. -/
theorem char_agree_examples :
    (["'A'", "'\\0'", "'\\t'", "'\\x53'", "'\"'", "'\\''", "'\\\\'", "'\\110'",
      "'\\x{75bcd15}'", "'\\u{75bcd15}'", "'\\u0041'", "'\\U0001F60A'", "'\\q'", "''",
      "'ab'", "'\\x'", "'\\x{}'", "'\\u12'", "'\\377'", "'\\400'"].map
      (fun s => Spec.charLit s.toList == Impl.charLit s.toList)) =
    [true, true, true, true, true, true, true, true, true, true, true, true, true, true,
     true, true, true, true, true, false] := by
  decide +kernel

end Thm
end Slang.Lex

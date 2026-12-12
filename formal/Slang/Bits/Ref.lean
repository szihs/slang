/-
Reference semantics for the core module's integer bit operations, on `BitVec w`.

Sources, in order of precedence:

* The doc comments on the core-module declarations, which are the only statement
  Slang makes about these functions:
  - `countbits`    source/slang/hlsl.meta.slang:10251-10254
    "Counts the number of set bits in the binary representation of a value."
  - `firstbithigh` source/slang/hlsl.meta.slang:11899-11907
    "The bit index number of the most significant bit, or returns -1 if `value` is
    either 0 if `value is a signed type and equal to -1.  If `value` is unsigned,
    or signed with positive value, the bit index returned is the highest 1-bit.
    If `value` is signed with negative value, the bit index returned is the
    highest 0-bit."
  - `firstbitlow`  source/slang/hlsl.meta.slang:12014-12017
    "The bit index number of the least significant set bit, or all ones (-1 when
    interpretted as signed) if `value` is 0."
  - `reversebits`  source/slang/hlsl.meta.slang:15757-15759
    "bit n of the result is equal to bit (width - 1 - n) of `value`."
  - `bitfieldExtract` / `bitfieldInsert` source/slang/core.meta.slang:3536-3551
    (range [offset, offset + bits - 1]; signedness not stated).
* Where those are silent (sign extension of `bitfieldExtract`, which offsets and
  widths are defined) we use GLSL 4.60 section 8.8 "Integer Functions":
  "bitfieldExtract ... If value is signed, the most significant bit will be
  replicated ... The result will be undefined if offset or bits is negative, or
  if the sum of offset and bits is greater than the number of bits used to store
  the operand."  The same section defines `bitfieldInsert`.

Bit positions are counted from the least significant bit (bit 0); this is what
the Slang doc comments say ("bit n of the result is equal to bit (width-1-n)",
"highest 1-bit") and what the HLSL documentation of `firstbithigh` /
`firstbitlow` says ("Gets the location of the first set bit starting from the
highest order bit and working downward"), and what the existing tests check
(tests/hlsl-intrinsic/firstbithigh64.slang: `firstbithigh(1ull << 36) == 36`).

All "position" results are `uint` (`BitVec 32`), with `uint(-1)` = all ones for
"no such bit".
-/

namespace Slang.Bits

/-- Signedness of a Slang integer type (`int8_t`/`uint8_t` and so on). -/
inductive Sign | s | u
  deriving DecidableEq, Repr

/-- `uint(-1)`, the "no bit found" answer. -/
abbrev none32 : BitVec 32 := BitVec.allOnes 32

/-- Number of 1 bits of `x` among positions `[0, n)`, as a `uint`. -/
def popc (x : BitVec w) : Nat → BitVec 32
  | 0 => 0#32
  | n + 1 => popc x n + (if x.getLsbD n then 1#32 else 0#32)

/-- Position of the highest 1 bit of `x` among positions `[0, n)`, or `uint(-1)`. -/
def hiBit (x : BitVec w) : Nat → BitVec 32
  | 0 => none32
  | n + 1 => if x.getLsbD n then BitVec.ofNat 32 n else hiBit x n

/-- Position of the lowest 1 bit of `x` among positions `[i, i + k)`, or `uint(-1)`. -/
def loBit (x : BitVec w) (i : Nat) : Nat → BitVec 32
  | 0 => none32
  | k + 1 => if x.getLsbD i then BitVec.ofNat 32 i else loBit x (i + 1) k

/-- The bits of `x` at positions `[0, n)` moved to positions `w-1-i`. -/
def revAux (x : BitVec w) : Nat → BitVec w
  | 0 => 0#w
  | n + 1 => revAux x n ||| (if x.getLsbD n then (1#w) <<< (w - 1 - n) else 0#w)

/-- `countbits`: number of 1 bits in the `w`-bit representation. -/
def refCountbits (x : BitVec w) : BitVec 32 := popc x w

/-- `firstbithigh`: highest 1 bit; for a negative signed value, highest 0 bit. -/
def refFirstbithigh (sg : Sign) (x : BitVec w) : BitVec 32 :=
  if sg = .s ∧ x.msb then hiBit (~~~x) w else hiBit x w

/-- `firstbitlow`: lowest 1 bit, `uint(-1)` for 0. Signedness plays no part. -/
def refFirstbitlow (x : BitVec w) : BitVec 32 := loBit x 0 w

/-- `reversebits`: bit `n` of the result is bit `w-1-n` of `x`. -/
def refReversebits (x : BitVec w) : BitVec w := revAux x w

/-- `bitfieldExtract(x, off, bits)` with `off`, `bits` already converted to width `w`;
defined when `off + bits ≤ w` (GLSL 4.60 §8.8). The field `[off, off+bits)` is moved
to bit 0; unsigned results are zero-extended, signed ones sign-extended from bit
`bits-1`; `bits = 0` gives 0 ("If bits is zero, the result will be zero").
In Lean `1 <<< w = 0`, so the mask `(1 <<< bits) - 1` is all ones when `bits = w`. -/
def refBitfieldExtract (sg : Sign) (x off bits : BitVec w) : BitVec w :=
  let field := (x >>> off) &&& ((1#w <<< bits) - 1#w)
  match sg with
  | .u => field
  | .s => if bits = 0#w then 0#w else (field <<< (BitVec.ofNat w w - bits)).sshiftRight' (BitVec.ofNat w w - bits)

/-- `bitfieldInsert(base, ins, off, bits)`, defined when `off + bits ≤ w`
(GLSL 4.60 §8.8): bits `[off, off+bits)` come from the low bits of `ins`, the rest
from `base`. -/
def refBitfieldInsert (base ins off bits : BitVec w) : BitVec w :=
  let m : BitVec w := (1#w <<< bits) - 1#w
  (base &&& ~~~(m <<< off)) ||| ((ins &&& m) <<< off)

/-- The GLSL precondition `offset + bits ≤ width`, without wrap-around. -/
def fieldOk (off bits : BitVec w) : Prop :=
  off.toNat + bits.toNat ≤ w

end Slang.Bits

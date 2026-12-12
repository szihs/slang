/-
`bits-oracle`: prints test cases for the core-module integer bit operations, one
JSON object per line, with the value the reference (`Slang.Bits.Ref`) expects and
the value the CPU-target model (`Slang.Bits.Targets`, GCC-family prelude branch)
predicts.

    bits-oracle cases <randomPerType> <seed>

Each line has `op`, `ty`, `w`, `signed`, the operands as unsigned bit patterns
(`x`, and for bitfield ops `ins`, `off`, `bits`), `ref`, and `cpu`, which is a
number, `"rejected"` (the C++ does not compile), `"ub"` (the result depends on an
undefined `__builtin_clz/ctz(0)` or an over-wide shift), or `"unmodelled"`.
`tools/bits_diff.py` turns the lines into Slang programs and compares.
-/
import Slang.Bits.Targets

open Slang.Bits

/-- A Slang integer type. -/
structure Ty where
  name : String
  w : Nat
  sg : Sign

def types : List Ty :=
  [⟨"int8_t", 8, .s⟩, ⟨"uint8_t", 8, .u⟩, ⟨"int16_t", 16, .s⟩, ⟨"uint16_t", 16, .u⟩,
   ⟨"int", 32, .s⟩, ⟨"uint", 32, .u⟩, ⟨"int64_t", 64, .s⟩, ⟨"uint64_t", 64, .u⟩]

/-! ### Inputs -/

/-- Edge inputs for width `w`: 0, 1, all ones, top bit only, max signed, top two bits,
alternating patterns, and for 64 bits values with bits only in the upper half. -/
def edgeInputs (w : Nat) : List Nat :=
  let top := 2 ^ (w - 1)
  let all := 2 ^ w - 1
  let base := [0, 1, 2, 3, all, all - 1, top, top - 1, top + 1, top + top / 2,
    all / 3, (all / 3) * 2, 2 ^ (w / 2), 2 ^ (w / 2) - 1]
  let wide := if w = 64 then [2 ^ 32, 2 ^ 40, 2 ^ 63 + 2 ^ 32, 0xFFFFFFFF00000000,
    0x00000001FFFFFFFF, 0x8000000100000000] else []
  (base ++ wide).eraseDups

/-- xorshift64 step, for reproducible random inputs. -/
def xorshift (s : UInt64) : UInt64 :=
  let s := s ^^^ (s <<< 13)
  let s := s ^^^ (s >>> 7)
  s ^^^ (s <<< 17)

/-- `n` pseudo-random `w`-bit patterns from `seed`, biased towards sparse values so
that leading/trailing-bit operations see both halves empty. -/
def randomInputs (w n : Nat) (seed : UInt64) : List Nat := Id.run do
  let mut s := if seed = 0 then 0x9E3779B97F4A7C15 else seed
  let mut out := []
  for i in [0:n] do
    s := xorshift s
    let r := s.toNat
    let v := match i % 4 with
      | 0 => r                                 -- dense
      | 1 => r >>> (r % w)                     -- high bits cleared
      | 2 => (r <<< (r % w)) % 2 ^ w           -- low bits cleared
      | _ => 2 ^ (r % w)                       -- one bit
    out := (v % 2 ^ w) :: out
  return out.reverse

/-! ### Reference and CPU-model values -/

def bv (w n : Nat) : BitVec w := BitVec.ofNat w n

/-- Render a CPU-model result: `ub` when the value changes with the undefined result
of `__builtin_clz/ctz(0)`. -/
def cpuVal (f : BitVec 32 → Out (BitVec 32)) : String :=
  match f 0#32, f (BitVec.allOnes 32) with
  | .ok a, .ok b => if a = b then toString a.toNat else "ub"
  | .rejected _, _ => "rejected"
  | _, _ => "rejected"

def outStr : Out (BitVec w) → String
  | .ok v => toString v.toNat
  | .rejected _ => "rejected"

def esc (s : String) : String := "\"" ++ s ++ "\""

def unaryLine (op : String) (t : Ty) (x : Nat) : String :=
  let xb := bv t.w x
  let (r, cpu) := match op with
    | "countbits" => (toString (refCountbits xb).toNat, outStr (countbitsCpu t.sg xb))
    | "firstbithigh" => (toString (refFirstbithigh t.sg xb).toNat,
        cpuVal (fun j => firstbithighCpu j t.sg xb))
    | "firstbitlow" => (toString (refFirstbitlow xb).toNat,
        cpuVal (fun j => firstbitlowCpu j t.sg xb))
    | _ => (toString (refReversebits xb).toNat, outStr (reversebitsCpu t.sg xb))
  "{" ++ s!"\"op\":{esc op},\"ty\":{esc t.name},\"w\":{t.w},\"signed\":{t.sg == .s}," ++
    s!"\"x\":{esc (toString x)},\"ref\":{esc r},\"cpu\":{esc cpu}" ++ "}"

/-- CPU model of the C-like `bitfieldExtract`: modelled for 32-bit operands only; C++
makes a shift by at least the width undefined (`clikeExtractHasUB`). -/
def extractCpu (t : Ty) (x off bits : Nat) : String :=
  if t.w ≠ 32 then "unmodelled"
  else if off ≥ 32 ∨ bits ≥ 32 ∨ (t.sg == .s ∧ bits = 0) then "ub"
  else match t.sg with
    | .u => toString (clikeExtractU (bv 32 x) (bv 32 off) (bv 32 bits)).toNat
    | .s => toString (clikeExtractS (bv 32 x) (bv 32 off) (bv 32 bits)).toNat

def insertCpu (t : Ty) (b i off bits : Nat) : String :=
  if t.w ≠ 32 then "unmodelled"
  else if off ≥ 32 ∨ bits ≥ 32 then "ub"
  else toString (clikeInsert (bv 32 b) (bv 32 i) (bv 32 off) (bv 32 bits)).toNat

def extractLine (t : Ty) (x off bits : Nat) : String :=
  let r := refBitfieldExtract t.sg (bv t.w x) (bv t.w off) (bv t.w bits)
  "{" ++ s!"\"op\":\"bitfieldExtract\",\"ty\":{esc t.name},\"w\":{t.w},\"signed\":{t.sg == .s}," ++
    s!"\"x\":{esc (toString x)},\"off\":{off},\"bits\":{bits}," ++
    s!"\"ref\":{esc (toString r.toNat)},\"cpu\":{esc (extractCpu t x off bits)}" ++ "}"

def insertLine (t : Ty) (b i off bits : Nat) : String :=
  let r := refBitfieldInsert (bv t.w b) (bv t.w i) (bv t.w off) (bv t.w bits)
  "{" ++ s!"\"op\":\"bitfieldInsert\",\"ty\":{esc t.name},\"w\":{t.w},\"signed\":{t.sg == .s}," ++
    s!"\"x\":{esc (toString b)},\"ins\":{esc (toString i)},\"off\":{off},\"bits\":{bits}," ++
    s!"\"ref\":{esc (toString r.toNat)},\"cpu\":{esc (insertCpu t b i off bits)}" ++ "}"

/-- (offset, bits) pairs with `offset + bits ≤ w`: the edges (0 bits, full width, a field
ending at the top bit) plus random ones. -/
def fields (w n : Nat) (seed : UInt64) : List (Nat × Nat) := Id.run do
  let mut out := [(0, 0), (0, w), (0, 1), (w - 1, 1), (0, w - 1), (1, w - 1), (w / 2, w / 2),
    (w, 0), (3, 4)]
  let mut s := seed + 77
  for _ in [0:n] do
    s := xorshift s
    let off := s.toNat % (w + 1)
    s := xorshift s
    let bits := s.toNat % (w - off + 1)
    out := out ++ [(off, bits)]
  return out.eraseDups

def cases (n : Nat) (seed : UInt64) : List String := Id.run do
  let mut lines := []
  let mut k : UInt64 := 0
  for t in types do
    k := k + 1
    let xs := (edgeInputs t.w ++ randomInputs t.w n (seed + k * 1000003)).eraseDups
    for op in ["countbits", "firstbithigh", "firstbitlow", "reversebits"] do
      for x in xs do
        lines := unaryLine op t x :: lines
    let fs := fields t.w n (seed + k)
    let ys := randomInputs t.w (fs.length) (seed + k * 31)
    let zs := randomInputs t.w (fs.length) (seed + k * 37)
    for ((off, bits), (y, z)) in fs.zip (ys.zip zs) do
      lines := extractLine t y off bits :: lines
      lines := insertLine t y z off bits :: lines
  return lines.reverse

def main (args : List String) : IO UInt32 := do
  match args with
  | ["cases", n, seed] =>
    for l in cases n.toNat! seed.toNat!.toUInt64 do
      IO.println l
    return 0
  | _ =>
    IO.eprintln "usage: bits-oracle cases <randomPerType> <seed>"
    return 2

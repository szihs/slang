/-
`fold-oracle`: prints integer test expressions with what each model expects, one JSON object
per line, for `tools/fold_diff.py`.

    fold-oracle cases <randomPerOpType> <seed>

Every value is printed as the 64-bit word that stores it (`lit`: the value at its width,
sign-extended for a signed type, zero-extended otherwise), in unsigned decimal. This is what
`uint64_t(v)` prints in Slang.

Fields of a binary case (`"k":"bin"`):
* `op`, `t` (operand type), `ct` (type of the right operand), `x`, `y`;
* `ref`: reference value, or `null` where it is undefined / target-defined;
* `sccp` / `front`: what SCCP / the front end fold to, or `null` when they do not fold;
* `vm`: what the bytecode VM computes, or `null` where the VM's C++ has undefined behaviour.
-/
import Slang.Fold.VMBin

open Slang.Fold

def typeName (t : MType) : String :=
  match t.width, t.signed with
  | 1, _ => "bool"
  | 8, true => "int8_t" | 16, true => "int16_t" | 32, true => "int" | 64, true => "int64_t"
  | 8, false => "uint8_t" | 16, false => "uint16_t" | 32, false => "uint" | 64, false => "uint64_t"
  | _, _ => "?"

def opName : BinOp → String
  | .add => "add" | .sub => "sub" | .mul => "mul" | .div => "div" | .rem => "rem"
  | .shl => "shl" | .shr => "shr" | .band => "band" | .bor => "bor" | .bxor => "bxor"
  | .eq => "eq" | .ne => "ne" | .lt => "lt" | .le => "le" | .gt => "gt" | .ge => "ge"
  | .land => "land" | .lor => "lor"

def unName : UnOp → String
  | .neg => "neg" | .bnot => "bnot" | .lnot => "lnot"

def word (v : BitVec 64) : String := toString v.toNat

def optWord : Option (BitVec 64) → String
  | some v => "\"" ++ word v ++ "\""
  | none => "null"

/-- Edge values of a type, as stored words. -/
def edges (t : MType) : List (BitVec 64) :=
  let w := t.width
  let min : BitVec 64 := lit t (BitVec.ofNat 64 (2 ^ (w - 1)))
  let raw : List (BitVec 64) :=
    [0, 1, 2, 3, BitVec.allOnes 64, BitVec.allOnes 64 - 1,
     BitVec.ofNat 64 (2 ^ (w - 1)), BitVec.ofNat 64 (2 ^ (w - 1) + 1),
     BitVec.ofNat 64 (2 ^ (w - 1) - 1), BitVec.ofNat 64 (2 ^ (w - 1) - 2),
     BitVec.ofNat 64 (w - 1), BitVec.ofNat 64 w, BitVec.ofNat 64 (w + 1),
     0x5555555555555555, 0xAAAAAAAAAAAAAAAA, 100]
  let _ := min
  (raw.map (lit t)).eraseDups

/-- A 64-bit xorshift generator, so that a seed gives the same cases everywhere. -/
def xorshift (s : UInt64) : UInt64 :=
  let s := s ^^^ (s <<< 13)
  let s := s ^^^ (s >>> 7)
  s ^^^ (s <<< 17)

def binOps : List BinOp :=
  [.add, .sub, .mul, .div, .rem, .shl, .shr, .band, .bor, .bxor, .eq, .ne, .lt, .le, .gt, .ge]

def binCase (op : BinOp) (t ct : MType) (x y : BitVec 64) : String :=
  "{\"k\":\"bin\",\"op\":\"" ++ opName op ++ "\",\"t\":\"" ++ typeName t ++
  "\",\"ct\":\"" ++ typeName ct ++ "\",\"x\":\"" ++ word x ++ "\",\"y\":\"" ++ word y ++
  "\",\"ref\":" ++ optWord (refBin op t ct x y) ++
  ",\"sccp\":" ++ optWord (sccpBin op t ct x y) ++
  ",\"front\":" ++ optWord (if frontBinFolds op t ct x y then some (frontBinVal op t ct x y) else none) ++
  ",\"vm\":" ++ optWord (vmBin op t ct x y) ++ "}"

def unCase (op : UnOp) (t : MType) (x : BitVec 64) : String :=
  "{\"k\":\"un\",\"op\":\"" ++ unName op ++ "\",\"t\":\"" ++ typeName t ++
  "\",\"x\":\"" ++ word x ++ "\",\"ref\":\"" ++ word (refUnVal op t x) ++
  "\",\"sccp\":" ++ optWord (if sccpUnFolds op t x then some (sccpUnVal op t x) else none) ++
  ",\"front\":" ++ optWord (if frontUnFolds op t x then some (frontUnVal op t x) else none) ++
  ",\"vm\":\"" ++ word (vmUn op t x) ++ "\"}"

def castCase (s d : MType) (x : BitVec 64) : String :=
  "{\"k\":\"cast\",\"t\":\"" ++ typeName s ++ "\",\"d\":\"" ++ typeName d ++
  "\",\"x\":\"" ++ word x ++ "\",\"ref\":\"" ++ word (refCast s d x) ++
  "\",\"sccp\":\"" ++ word (sccpCast d x) ++ "\",\"front\":\"" ++ word (frontCast d x) ++ "\"}"

def cases (randomPerOpType : Nat) (seed : UInt64) : IO Unit := do
  let out ← IO.getStdout
  let mut s := if seed == 0 then 0x9E3779B97F4A7C15 else seed
  for t in intTypes do
    -- Every operator on every pair of edge values.
    for op in binOps do
      for x in edges t do
        for y in edges t do
          out.putStrLn (binCase op t t x y)
      -- Random pairs.
      for _ in [0:randomPerOpType] do
        s := xorshift s
        let x := lit t (BitVec.ofNat 64 s.toNat)
        s := xorshift s
        -- Half of the random right operands are small, so shifts and divisions see
        -- in-range counts and small divisors.
        let y := if s % 2 == 0 then lit t (BitVec.ofNat 64 (s.toNat % 70))
                 else lit t (BitVec.ofNat 64 s.toNat)
        out.putStrLn (binCase op t t x y)
    -- Shifts whose count has another type.
    for ct in intTypes do
      if ct != t then
        for op in [BinOp.shl, .shr] do
          for x in [lit t 1, lit t (BitVec.allOnes 64), lit t 0x5555555555555555] do
            for y in edges ct do
              out.putStrLn (binCase op t ct x y)
    for op in [UnOp.neg, .bnot, .lnot] do
      for x in edges t do
        out.putStrLn (unCase op t x)
  -- `&&` and `||` on bool operands.
  for op in [BinOp.land, .lor] do
    for x in [(0 : BitVec 64), 1] do
      for y in [(0 : BitVec 64), 1] do
        out.putStrLn (binCase op .bool .bool x y)
  -- Casts between every pair of integer and bool types.
  for sTy in MType.bool :: intTypes do
    for d in MType.bool :: intTypes do
      for x in (if sTy == .bool then [(0 : BitVec 64), 1] else edges sTy) do
        out.putStrLn (castCase sTy d x)

def main (args : List String) : IO UInt32 := do
  match args with
  | ["cases", n, seed] =>
    cases n.toNat! (UInt64.ofNat seed.toNat!)
    pure 0
  | _ =>
    IO.eprintln "usage: fold-oracle cases <randomPerOpType> <seed>"
    pure 1

import Slang.Float.IEEE
import Slang.Float.Sccp

/-
`float-oracle`: reads lines `<fmt> <op> <hex a> [<hex b> [<hex c>]]` on stdin and prints one
result per line from the bit-pattern model in `Slang.Float.IEEE` (no Lean `Float` involved).

fmt: h (binary16), s (binary32), d (binary64).
Float results print as hex bits, Boolean results as 0/1, integer results in decimal, and an
undefined or target-defined result as `TD`.
-/
open Slang.Float

def fmtOf : String → Option Fmt
  | "h" => some half
  | "s" => some single
  | "d" => some double
  | _ => none

def hexDigits (n : Nat) (w : Nat) : String :=
  let s := String.ofList (Nat.toDigits 16 n)
  "0x" ++ String.ofList (List.replicate (w - s.length) '0') ++ s

def parseHex (s : String) : Option Nat :=
  let s := if s.startsWith "0x" || s.startsWith "0X" then s.drop 2 else s
  s.foldl (fun acc c => acc.bind fun a =>
    if c.isDigit then some (a * 16 + (c.toNat - '0'.toNat))
    else if 'a' ≤ c ∧ c ≤ 'f' then some (a * 16 + (c.toNat - 'a'.toNat + 10))
    else if 'A' ≤ c ∧ c ≤ 'F' then some (a * 16 + (c.toNat - 'A'.toNat + 10))
    else none) (some 0)

def b2s (b : Bool) : String := if b then "1" else "0"
def oi (o : Option Int) : String := match o with | some v => toString v | none => "TD"

def run (f : Fmt) (op : String) (a b c : Nat) : Option String :=
  let fx (r : Nat) := some (hexDigits r (f.width / 4))
  match op with
  | "add" => fx (add f a b) | "sub" => fx (sub f a b) | "mul" => fx (mul f a b)
  | "div" => fx (div f a b) | "fmod" => fx (fmod f a b)
  | "eq" => some (b2s (eq f a b)) | "ne" => some (b2s (ne f a b))
  | "lt" => some (b2s (lt f a b)) | "le" => some (b2s (le f a b))
  | "gt" => some (b2s (gt f a b)) | "ge" => some (b2s (ge f a b))
  | "not_lt" => some (b2s (!lt f a b))
  | "min" => fx (minNum f a b) | "max" => fx (maxNum f a b)
  | "clamp" => fx (minNum f (maxNum f a b) c)
  | "neg" => fx (neg f a) | "abs" => fx (abs f a)
  | "sign" =>
      if isNaN f a then some "TD"
      else some (if isZero f a then "0" else if sgn f a then "-1" else "1")
  | "toBool" => some (b2s (!isZero f a))
  | "toI32" => some (oi (toInt f (-2^31) (2^31 - 1) a))
  | "toU32" => some (oi (toInt f 0 (2^32 - 1) a))
  | "toI64" => some (oi (toInt f (-2^63) (2^63 - 1) a))
  | "toH" => some (hexDigits (cvt f half a) 4)
  | "toS" => some (hexDigits (cvt f single a) 8)
  | "toD" => some (hexDigits (cvt f double a) 16)
  -- `a` is the two's-complement bits of a 32-bit signed integer.
  | "ofI32" => fx (ofInt f (if a ≥ 2^31 then (a : Int) - 2^32 else a))
  | "ofU32" => fx (ofInt f a)
  -- SCCP's fold: the operation in binary64, then `IRBuilder::getFloatValue`.
  | "sccp_add" => fx (sccpBin f add a b) | "sccp_sub" => fx (sccpBin f sub a b)
  | "sccp_mul" => fx (sccpBin f mul a b) | "sccp_div" => fx (sccpBin f div a b)
  | "sccp_fmod" => fx (sccpBin f fmod a b)
  | _ => none

def processLine (line : String) : String :=
  match (line.splitOn " ").filter (· ≠ "") with
  | fs :: op :: args =>
    match fmtOf fs with
    | none => "ERR fmt"
    | some f =>
      let vals := args.map parseHex
      if vals.any (·.isNone) then "ERR hex"
      else
        let v := vals.map (·.getD 0)
        match run f op (v.getD 0 0) (v.getD 1 0) (v.getD 2 0) with
        | some r => r
        | none => "ERR op"
  | _ => "ERR line"

partial def loop (h : IO.FS.Stream) (o : IO.FS.Stream) : IO Unit := do
  let line ← h.getLine
  if line.isEmpty then return
  let l := line.trimAsciiEnd.toString
  if !l.isEmpty then o.putStrLn (processLine l)
  loop h o

def main : IO Unit := do
  loop (← IO.getStdin) (← IO.getStdout)

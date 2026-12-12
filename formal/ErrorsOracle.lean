/-
errors-oracle: expected printed values for the programs `tools/errors_diff.py` generates.

Usage: errors-oracle FILE   (program descriptions; see Slang/Errors/Oracle.lean)
-/
import Slang.Errors.Oracle

def main (args : List String) : IO UInt32 := do
  match args with
  | [path] =>
    let text ← IO.FS.readFile path
    for l in Slang.Errors.Oracle.runAll text do
      IO.println l
    return 0
  | _ =>
    IO.eprintln "usage: errors-oracle FILE"
    return 2

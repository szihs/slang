/-
modules-oracle: expected outcomes for the programs `tools/modules_diff.py` generates.

Usage: modules-oracle FILE   (program descriptions; see Slang/Modules/Oracle.lean)
-/
import Slang.Modules.Oracle

def main (args : List String) : IO UInt32 := do
  match args with
  | [path] =>
    let text ← IO.FS.readFile path
    for l in Slang.Modules.Oracle.runAll text do
      IO.println l
    return 0
  | _ =>
    IO.eprintln "usage: modules-oracle FILE"
    return 2
